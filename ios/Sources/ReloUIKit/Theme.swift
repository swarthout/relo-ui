#if canImport(UIKit)
import UIKit
import ReloCore

private final class FontCache: @unchecked Sendable {
    static let shared = FontCache()
    let entries = NSCache<NSString, UIFont>()
    private init() { entries.countLimit = 256 }
}

public struct RemoteTheme: @unchecked Sendable, Equatable {
    public var colors: [String: UIColor]
    public var fontSizes: [String: CGFloat]
    public var radii: [String: CGFloat]
    public init(colors: [String: UIColor] = [:], fontSizes: [String: CGFloat] = [:], radii: [String: CGFloat] = [:]) {
        self.colors = colors; self.fontSizes = fontSizes; self.radii = radii
    }
    public func merging(_ scope: DocumentTheme) -> RemoteTheme {
        var result = self
        for (name, value) in scope.colors {
            guard let variants = value.object else { continue }
            func rgba(_ source: String) -> UIColor {
                let text = String(source.dropFirst()), number = UInt64(text, radix: 16) ?? 0
                let rgb = text.count == 8 ? number >> 8 : number
                return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: text.count == 8 ? CGFloat(number & 255) / 255 : 1)
            }
            let light = rgba(variants["light"]?.string ?? variants["dark"]!.string!), dark = rgba(variants["dark"]?.string ?? variants["light"]!.string!)
            result.colors[name] = UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
        }
        for (name, radius) in scope.radii { result.radii[name] = radius.number.map { CGFloat($0) } }
        for (name, size) in scope.fonts { result.fontSizes[name] = size.number.map { CGFloat($0) } }
        return result
    }

    public func color(_ name: String, traits: UITraitCollection) -> UIColor {
        if let color = colors[name] { return color.resolvedColor(with: traits) }
        let dark = traits.userInterfaceStyle == .dark
        let foreground = dark ? UIColor(white: 0.98, alpha: 1) : UIColor(red: 0.094, green: 0.094, blue: 0.106, alpha: 1)
        let background = dark ? UIColor(red: 0.035, green: 0.035, blue: 0.043, alpha: 1) : UIColor(white: 0.98, alpha: 1)
        let card = dark ? UIColor(red: 0.094, green: 0.094, blue: 0.106, alpha: 1) : .white
        let muted = dark ? UIColor(red: 0.153, green: 0.153, blue: 0.165, alpha: 1) : UIColor(red: 0.957, green: 0.957, blue: 0.961, alpha: 1)
        let secondary = dark ? UIColor(red: 0.631, green: 0.631, blue: 0.667, alpha: 1) : UIColor(red: 0.443, green: 0.443, blue: 0.478, alpha: 1)
        let border = dark ? UIColor(red: 0.247, green: 0.247, blue: 0.275, alpha: 1) : UIColor(red: 0.894, green: 0.894, blue: 0.906, alpha: 1)
        let accent = dark ? UIColor(red: 0.655, green: 0.953, blue: 0.816, alpha: 1) : UIColor(red: 0.078, green: 0.424, blue: 0.322, alpha: 1)
        let danger = dark ? UIColor(red: 0.988, green: 0.647, blue: 0.647, alpha: 1) : UIColor(red: 0.725, green: 0.11, blue: 0.11, alpha: 1)
        return ["foreground": foreground, "primary": foreground, "background": background, "surface": card, "card": card, "card-foreground": foreground, "muted": muted, "secondary": secondary, "muted-foreground": secondary, "secondary-foreground": foreground, "border": border, "separator": border, "input": border, "ring": accent, "accent": accent, "accent-foreground": dark ? UIColor(red: 0.02, green: 0.18, blue: 0.13, alpha: 1) : .white, "on-accent": dark ? UIColor(red: 0.02, green: 0.18, blue: 0.13, alpha: 1) : .white, "primary-foreground": background, "danger": danger, "destructive": danger, "on-danger": .white, "destructive-foreground": .white, "surface-disabled": muted, "disabled": secondary, "success": dark ? UIColor(red: 0.64, green: 0.83, blue: 0.23, alpha: 1) : UIColor(red: 0.30, green: 0.48, blue: 0.07, alpha: 1), "on-success": UIColor(red: 0.06, green: 0.13, blue: 0, alpha: 1), "warning": dark ? UIColor(red: 1, green: 0.60, blue: 0.35, alpha: 1) : UIColor(red: 0.76, green: 0.30, blue: 0.10, alpha: 1)][name] ?? .clear
    }
    public func font(_ role: String, traits: UITraitCollection, weight: UIFont.Weight? = nil) -> UIFont {
        let defaults: [String: CGFloat] = ["large-title": 34, "title": 28, "headline": 18, "body": 15, "callout": 14, "caption": 12, "button": 14]
        let size = fontSizes[role] ?? defaults[role] ?? 15
        let defaultWeight: UIFont.Weight = ["large-title", "title", "headline", "button"].contains(role) ? .bold : .regular
        let style: UIFont.TextStyle = role == "title" ? .title1 : role == "headline" ? .headline : role == "caption" ? .caption1 : .body
        let key = "\(style.rawValue)|\(size)|\((weight ?? defaultWeight).rawValue)|\(traits.preferredContentSizeCategory.rawValue)|\(traits.legibilityWeight.rawValue)" as NSString
        if let font = FontCache.shared.entries.object(forKey: key) { return font }
        let font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight ?? defaultWeight), compatibleWith: traits)
        FontCache.shared.entries.setObject(font, forKey: key)
        return font
    }
}

extension UIView {
    var reloNodeID: String? { get { accessibilityIdentifier?.hasPrefix("relo:") == true ? String(accessibilityIdentifier!.dropFirst(5)) : nil } set { accessibilityIdentifier = newValue.map { "relo:\($0)" } } }
}
#endif
