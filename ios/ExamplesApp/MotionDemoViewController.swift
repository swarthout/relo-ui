import UIKit
import ReloUI
import ReloUIComponents

struct MotionDemoPage: Sendable {
    let id, title, detail: String
    static let all: [MotionDemoPage] = [
        .init(id: "springs", title: "Springs & interruption", detail: "Compare presets, tune physics, and retarget in flight."),
        .init(id: "appearance", title: "Appearance transitions", detail: "Spring colors, opacity, corners, borders and shadows."),
        .init(id: "transforms", title: "Transforms & direction", detail: "Translation, scale, rotation, pivots and RTL."),
        .init(id: "layout", title: "Layout & reorder", detail: "Intrinsic expansion, dimensions, spacing and keyed rows."),
        .init(id: "presence", title: "Enter, exit & surfaces", detail: "Retained state, removal, dialogs and edge sheets."),
        .init(id: "components", title: "Library & custom components", detail: "Relo UI controls, reusable XML and a UIKit adapter."),
        .init(id: "timing", title: "Timing, loops & policies", detail: "Tweens, variants, precedence and reduced motion.")
    ]

    func document(bundle: Bundle = .main) throws -> RemoteDocument {
        func source(_ name: String) throws -> String {
            guard let url = bundle.url(forResource: name, withExtension: "xml", subdirectory: "motion") else {
                throw ReloError(message: "Missing bundled motion demo: \(name)")
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        return try RemoteDocument(source: source(id))
    }
}

@MainActor final class MotionDemoGalleryViewController: UITableViewController {
    init() { super.init(style: .insetGrouped); title = "Animation studio" }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "motion")
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { "Explore the motion API" }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Works offline. Tap again before an animation finishes to feel interruption. Every page has a Motion policy menu and Reset button. System follows iOS Reduce Motion."
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { MotionDemoPage.all.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let page = MotionDemoPage.all[indexPath.row], cell = tableView.dequeueReusableCell(withIdentifier: "motion", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = page.title; content.secondaryText = page.detail
        content.secondaryTextProperties.numberOfLines = 2
        content.image = UIImage(systemName: ["waveform.path", "paintpalette", "move.3d", "rectangle.3.group", "square.stack", "square.grid.2x2", "timer"][indexPath.row])
        cell.contentConfiguration = content; cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "motion-page-\(page.id)"
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        navigationController?.pushViewController(MotionDemoViewController(page: MotionDemoPage.all[indexPath.row]), animated: true)
    }
}

@MainActor final class MotionDemoViewController: UIViewController {
    let page: MotionDemoPage
    private(set) var session: RemoteSession?
    private var remote: RemoteViewController?
    init(page: MotionDemoPage) { self.page = page; super.init(nibName: nil, bundle: nil); title = page.title }
    required init?(coder: NSCoder) { fatalError() }

    static func runtime() -> ReloUI {
        let runtime = ReloUI()
        ReloUIComponents.install(into: runtime)
        _ = runtime.viewComponent("MotionEmblem") { _ in MotionEmblemAdapter() }
        return runtime
    }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .systemBackground
        do {
            let session = try Self.runtime().session(document: page.document())
            self.session = session
            session.onError = { [weak self] error in self?.report(error.message) }
            let remote = RemoteViewController(session: session, sizing: .viewport)
            self.remote = remote; addChild(remote); view.addSubview(remote.view)
            remote.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                remote.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                remote.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
                remote.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                remote.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
            ])
            remote.didMove(toParent: self)
            let reset = UIBarButtonItem(title: "Reset", primaryAction: UIAction { [weak self] _ in
                do { try self?.session?.reset() } catch { self?.report(String(describing: error)) }
            })
            reset.accessibilityIdentifier = "motion-reset"
            navigationItem.rightBarButtonItems = [reset]
            updatePolicyMenu()
        } catch { report(String(describing: error)) }
    }
    private func updatePolicyMenu() {
        let actions = [MotionPolicy.system, .reduced, .off].map { policy in
            UIAction(title: policy.rawValue.capitalized, state: session?.motionPolicy == policy ? .on : .off) { [weak self] _ in
                self?.session?.motionPolicy = policy; self?.updatePolicyMenu()
            }
        }
        let item = UIBarButtonItem(title: "Motion", menu: UIMenu(title: "Page motion policy", children: actions))
        item.accessibilityIdentifier = "motion-policy"
        var items = navigationItem.rightBarButtonItems ?? []
        items.removeAll { $0.accessibilityIdentifier == "motion-policy" }
        items.append(item); navigationItem.rightBarButtonItems = items
    }
    private func report(_ message: String) {
        guard isViewLoaded, presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Animation demo", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
    }
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { remote?.detach(); session?.close() }
    }
}

struct MotionEmblemProps: Codable, Equatable { let label: String }
@MainActor final class MotionEmblemAdapter: NativeViewAdapter {
    typealias Props = MotionEmblemProps
    let emblem = MotionEmblemView()
    var view: UIView { emblem }
    func update(_ props: Props) { emblem.accessibilityLabel = props.label }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? { CGSize(width: 64, height: 64) }
}

/// Custom native drawing only. Relo's containing node owns all motion.
@MainActor final class MotionEmblemView: UIView {
    init() { super.init(frame: .zero); isOpaque = false; isAccessibilityElement = true; contentMode = .redraw }
    required init?(coder: NSCoder) { fatalError() }
    override func tintColorDidChange() { super.tintColorDidChange(); setNeedsDisplay() }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let radius = min(bounds.width, bounds.height) / 2
        context.translateBy(x: bounds.midX, y: bounds.midY)
        tintColor.setFill()
        for i in 0..<6 {
            context.saveGState(); context.rotate(by: CGFloat(i) * .pi / 3)
            UIBezierPath(ovalIn: CGRect(x: -radius * 0.18, y: -radius * 0.9, width: radius * 0.36, height: radius * 0.6)).fill()
            context.restoreGState()
        }
        UIColor.systemBackground.setFill()
        UIBezierPath(ovalIn: CGRect(x: -radius * 0.23, y: -radius * 0.23, width: radius * 0.46, height: radius * 0.46)).fill()
        tintColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: -radius * 0.1, y: -radius * 0.1, width: radius * 0.2, height: radius * 0.2)).fill()
    }
}
