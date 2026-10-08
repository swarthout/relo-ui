import UIKit
import ReloUI

struct SteamChromeProps: Codable, Equatable {
    let mode: String
    let back: Bool?
}

@MainActor final class SteamChromeAdapter: NativeViewAdapter {
    typealias Props = SteamChromeProps
    private let chrome: SteamChromeView
    var view: UIView { chrome }

    init(emit: @escaping (String, JSONValue) -> Void) { chrome = SteamChromeView(emit: emit) }
    static func validate(_ props: Props) throws {
        guard ["header", "tabs"].contains(props.mode) else {
            throw ReloError(code: "invalidArguments", message: "Invalid Steam chrome mode")
        }
    }
    func update(_ props: Props) { chrome.update(props) }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? {
        CGSize(width: proposal.width.isFinite && proposal.width < 1_000_000 ? proposal.width : 390,
               height: chrome.mode == "tabs" ? 60 : 92)
    }
}

@MainActor private final class SteamChromeView: UIView {
    private let emit: (String, JSONValue) -> Void
    private var props: SteamChromeProps?
    var mode: String { props?.mode ?? "header" }
    private var controls: [UIView] = []

    init(emit: @escaping (String, JSONValue) -> Void) {
        self.emit = emit
        super.init(frame: .zero)
        backgroundColor = UIColor(red: 0.105, green: 0.118, blue: 0.145, alpha: 1)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ props: SteamChromeProps) {
        guard self.props != props else { return }
        self.props = props
        controls.forEach { $0.removeFromSuperview() }; controls.removeAll()
        if props.mode == "header" { buildHeader(back: props.back == true) }
        else { buildTabs() }
        setNeedsLayout()
    }

    private func label(_ title: String, size: CGFloat, color: UIColor = .white, weight: UIFont.Weight = .regular) -> UILabel {
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        addSubview(label); controls.append(label)
        return label
    }
    private func button(_ symbol: String, title: String, event: String, selected: Bool = false) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)), for: .normal)
        button.tintColor = selected ? UIColor(red: 0.15, green: 0.62, blue: 0.98, alpha: 1) : UIColor(white: 0.8, alpha: 1)
        button.accessibilityLabel = title
        button.addAction(UIAction { [weak self] _ in self?.emit(event, .object([:])) }, for: .touchUpInside)
        addSubview(button); controls.append(button)
        return button
    }
    private func buildHeader(back: Bool) {
        if back { _ = button("chevron.left", title: "Back", event: "back") }
        let logo = label("◉  STEAM", size: 17, color: UIColor(white: 0.58, alpha: 1), weight: .bold)
        logo.backgroundColor = UIColor(red: 0.15, green: 0.17, blue: 0.20, alpha: 1)
        logo.accessibilityIdentifier = "steam-logo"
        _ = button("magnifyingglass", title: "Search", event: "search")
        _ = button("ellipsis", title: "More", event: "menu")
        let avatar = label("●", size: 31, color: UIColor(red: 0.6, green: 0.72, blue: 0.78, alpha: 1))
        avatar.textAlignment = .center
        avatar.backgroundColor = UIColor(red: 0.17, green: 0.26, blue: 0.29, alpha: 1)
        for title in ["MENU ⌄", "WISHLIST", "WALLET"] { _ = label(title, size: 13, color: UIColor(white: 0.81, alpha: 1)) }
    }
    private func buildTabs() {
        let tabs: [(String, String, String, Bool)] = [
            ("tag.fill", "Store", "store", true), ("newspaper.fill", "Community", "community", false),
            ("shield.fill", "Steam Guard", "community", false), ("bell.fill", "Notifications", "community", false),
            ("line.3.horizontal", "Menu", "menu", false)
        ]
        for tab in tabs { _ = button(tab.0, title: tab.1, event: tab.2, selected: tab.3) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let props else { return }
        if props.mode == "tabs" {
            let width = bounds.width / CGFloat(max(1, controls.count))
            for (index, view) in controls.enumerated() {
                view.frame = CGRect(x: CGFloat(index) * width, y: 4, width: width, height: 48)
            }
            return
        }
        let back = props.back == true
        var index = 0
        if back { controls[index].frame = CGRect(x: 6, y: 4, width: 40, height: 48); index += 1 }
        let leading: CGFloat = back ? 46 : 18
        let trailing: CGFloat = 106
        controls[index].frame = CGRect(x: leading, y: 8, width: max(120, bounds.width - leading - trailing), height: 40); index += 1
        controls[index].frame = CGRect(x: bounds.width - 105, y: 4, width: 38, height: 48); index += 1
        controls[index].frame = CGRect(x: bounds.width - 67, y: 4, width: 30, height: 48); index += 1
        controls[index].frame = CGRect(x: bounds.width - 39, y: 8, width: 30, height: 38); index += 1
        let menuWidth = bounds.width / 3
        for menuIndex in 0..<3 {
            controls[index + menuIndex].frame = CGRect(x: CGFloat(menuIndex) * menuWidth, y: 54, width: menuWidth, height: 35)
            (controls[index + menuIndex] as? UILabel)?.textAlignment = .center
        }
    }
}
