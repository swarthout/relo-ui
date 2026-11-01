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
        // Exact sRGB equivalents from Tailwind's default palette, shared with web/Android.
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let foreground = rgb(dark ? 0xfafafa : 0x18181b)
        let background = rgb(dark ? 0x09090b : 0xfafafa)
        let card = rgb(dark ? 0x18181b : 0xffffff)
        let muted = rgb(dark ? 0x27272a : 0xf4f4f5)
        let secondary = rgb(dark ? 0xa1a1aa : 0x71717a)
        let border = rgb(dark ? 0x3f3f46 : 0xe4e4e7)
        let accent = rgb(dark ? 0x51a2ff : 0x155dfb)
        let onAccent = rgb(dark ? 0x162456 : 0xffffff)
        let danger = rgb(dark ? 0xff6467 : 0xe7000b)
        let onDanger = rgb(dark ? 0x460809 : 0xffffff)
        return [
            "foreground": foreground, "primary": foreground,
            "background": background, "surface": card, "card": card, "card-foreground": foreground,
            "muted": muted, "secondary": secondary, "muted-foreground": secondary,
            "secondary-foreground": foreground, "border": border, "separator": border, "input": border,
            "ring": accent, "accent": accent, "accent-foreground": onAccent, "on-accent": onAccent,
            "primary-foreground": background, "danger": danger, "destructive": danger,
            "on-danger": onDanger, "destructive-foreground": onDanger,
            "surface-disabled": muted, "disabled": secondary,
            "success": rgb(dark ? 0x7bf1a8 : 0x008236),
            "on-success": rgb(dark ? 0x032e15 : 0xffffff),
            "warning": rgb(dark ? 0xffd230 : 0xa65f00),
        ][name] ?? .clear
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
