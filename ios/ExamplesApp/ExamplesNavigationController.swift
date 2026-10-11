import UIKit

/// Gallery navigation belongs to the examples host, outside downloaded demo UI.
@MainActor final class ExamplesNavigationController: UINavigationController, UINavigationControllerDelegate {
    private let repository: DemoRepository

    init(rootViewController: UIViewController, repository: DemoRepository) {
        self.repository = repository
        super.init(rootViewController: rootViewController)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        setNavigationBarHidden(false, animated: animated)
        overrideUserInterfaceStyle = viewController.overrideUserInterfaceStyle
        guard !(viewController is GalleryViewController) else { return }
        var items = viewController.navigationItem.rightBarButtonItems ?? []
        guard !items.contains(where: { $0.accessibilityIdentifier == "examples-list" }) else { return }
        let examples = UIBarButtonItem(title: "Examples", style: .plain, target: self, action: #selector(showExamples))
        examples.accessibilityLabel = "Back to examples"
        examples.accessibilityIdentifier = "examples-list"
        items.insert(examples, at: 0)
        viewController.navigationItem.rightBarButtonItems = items
    }

    @objc private func showExamples() {
        // A demo may be inside a modal navigation stack. Return to the main
        // gallery in one action rather than exposing another gallery in the modal.
        let main = view.window?.rootViewController as? ExamplesNavigationController ?? self
        main.view.endEditing(true)
        let returnToGallery: () -> Void = {
            if main.viewControllers.first is GalleryViewController {
                main.popToRootViewController(animated: true)
            } else {
                main.setViewControllers([GalleryViewController(repository: main.repository)], animated: true)
            }
        }
        if main.presentedViewController != nil { main.dismiss(animated: true, completion: returnToGallery) }
        else { returnToGallery() }
    }
}
