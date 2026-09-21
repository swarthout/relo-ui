import SwiftUI
import UIKit

struct UIKitCounter: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIKitCounterViewController {
        UIKitCounterViewController()
    }

    func updateUIViewController(
        _ uiViewController: UIKitCounterViewController,
        context: Context
    ) {}
}

@MainActor
final class UIKitCounterViewController: UIViewController {
    private(set) var count = 0

    let countLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.accessibilityIdentifier = "count-label"
        return label
    }()

    let incrementButton: UIButton = {
        var configuration = UIButton.Configuration.filled()
        configuration.title = "Increment UIKit counter"
        let button = UIButton(configuration: configuration)
        button.accessibilityIdentifier = "increment-button"
        return button
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let stack = UIStackView(arrangedSubviews: [countLabel, incrementButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
        ])

        incrementButton.addTarget(self, action: #selector(increment), for: .touchUpInside)
        refreshLabel()
    }

    @objc private func increment() {
        count += 1
        refreshLabel()
    }

    private func refreshLabel() {
        countLabel.text = "UIKit count: \(count)"
    }
}

