@_exported import ReloCore
@_exported import ReloUIKit

#if canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
import UIKit

@MainActor public struct RemoteView: UIViewControllerRepresentable {
    public let session: RemoteSession
    public var sizing: RemoteSizing
    public var theme: RemoteTheme

    public init(session: RemoteSession, sizing: RemoteSizing = .content, theme: RemoteTheme = .init()) {
        self.session = session; self.sizing = sizing; self.theme = theme
    }
    public func makeUIViewController(context: Context) -> RemoteHostingController {
        RemoteHostingController(session: session, sizing: sizing, theme: theme)
    }
    public func updateUIViewController(_ controller: RemoteHostingController, context: Context) {
        controller.update(session: session, sizing: sizing, theme: theme)
    }
    public func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: RemoteHostingController, context: Context) -> CGSize? {
        uiViewController.measuredSize(width: proposal.width, height: proposal.height, sizing: sizing)
    }
    public static func dismantleUIViewController(_ controller: RemoteHostingController, coordinator: ()) {
        controller.detach()
    }
}

@MainActor public final class RemoteHostingController: UIViewController {
    private var remote: RemoteViewController
    init(session: RemoteSession, sizing: RemoteSizing, theme: RemoteTheme) {
        remote = RemoteViewController(session: session, sizing: sizing, theme: theme); super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    public override func viewDidLoad() { super.viewDidLoad(); install(remote) }
    private func install(_ controller: RemoteViewController) {
        addChild(controller); view.addSubview(controller.view); controller.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor), controller.view.topAnchor.constraint(equalTo: view.topAnchor), controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        controller.didMove(toParent: self)
    }
    func update(session: RemoteSession, sizing: RemoteSizing, theme: RemoteTheme) {
        if remote.session !== session {
            remote.willMove(toParent: nil); remote.detach(); remote.view.removeFromSuperview(); remote.removeFromParent()
            remote = RemoteViewController(session: session, sizing: sizing, theme: theme); install(remote)
        } else { remote.update(sizing: sizing, theme: theme) }
        preferredContentSize = remote.view.intrinsicContentSize
    }
    func detach() { remote.detach() }
    func measuredSize(width: CGFloat?, height: CGFloat?, sizing: RemoteSizing) -> CGSize {
        let width = width ?? UIScreen.main.bounds.width
        remote.view.bounds.size.width = width; remote.view.setNeedsLayout(); remote.view.layoutIfNeeded()
        if sizing == .viewport { return CGSize(width: width, height: height ?? UIScreen.main.bounds.height) }
        let intrinsic = remote.view.intrinsicContentSize
        return CGSize(width: width, height: max(0, intrinsic.height))
    }
}
#endif
