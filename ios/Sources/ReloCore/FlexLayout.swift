import Foundation

public enum FlexAlign: Sendable { case start, center, end, stretch }
public enum FlexJustify: Sendable { case start, center, end, between, around, evenly }

public enum LayoutLength: Sendable, Equatable {
    case fixed(Double), fraction(Double)
    public func resolve(_ limit: Double?) -> Double? {
        switch self { case .fixed(let value): value; case .fraction(let value): limit.map { $0 * value } }
    }
}

public struct LayoutStyle: Sendable {
    public var horizontal: Bool?, reverse = false, wrap = false, wrapReverse = false
    public var grow = 0.0, shrink = 1.0
    public var basis: LayoutLength?, width: LayoutLength?, height: LayoutLength?
    public var minWidth: LayoutLength?, minHeight: LayoutLength?, maxWidth: LayoutLength?, maxHeight: LayoutLength?
    public var gapX = 0.0, gapY = 0.0
    public var align: FlexAlign = .stretch, alignSelf: FlexAlign?
    public var justify: FlexJustify = .start, content: FlexJustify = .start
    public var stretchLines = true

    public init() {}

    public static func parse(_ classes: String) -> LayoutStyle {
#if !RELO_LEGACY_CORE
        return SharedLayout.style(classes)
#else
        var style = LayoutStyle()
        for token in classes.split(whereSeparator: { $0.isWhitespace }).map(String.init) { _ = style.apply(token) }
        return style
#endif
    }
    public static func accepts(_ token: String) -> Bool {
#if !RELO_LEGACY_CORE
        return SharedLayout.accepts(token)
#else
        var style = LayoutStyle(); return style.apply(token)
#endif
    }

    @discardableResult mutating func apply(_ token: String) -> Bool {
        func alignment(_ text: String) -> FlexAlign? { ["start": .start, "center": .center, "end": .end, "stretch": .stretch][text] }
        func justification(_ text: String) -> FlexJustify? { ["start": .start, "center": .center, "end": .end, "between": .between, "around": .around, "evenly": .evenly][text] }
        func length(_ text: String) -> LayoutLength? {
            if text == "full" { return .fraction(1) }
            let fractions = ["1/2": 0.5, "1/3": 1.0/3, "2/3": 2.0/3, "1/4": 0.25, "3/4": 0.75]
            if let value = fractions[text] { return .fraction(value) }
            if let value = Double(text), value >= 0, value <= 999, value * 2 == (value * 2).rounded() { return .fixed(value * 4) }
            return nil
        }
        switch token {
        case "fill": width = .fraction(1); height = .fraction(1)
        case "flex-row", "flex-row-reverse", "flex-col", "flex-col-reverse": horizontal = token.hasPrefix("flex-row"); reverse = token.hasSuffix("reverse")
        case "flex-wrap", "flex-wrap-reverse", "flex-nowrap": wrap = token != "flex-nowrap"; wrapReverse = token == "flex-wrap-reverse"
        case "flex-1": grow = 1; shrink = 1; basis = .fixed(0)
        case "flex-auto": grow = 1; shrink = 1; basis = nil
        case "flex-initial": grow = 0; shrink = 1; basis = nil
        case "flex-none": grow = 0; shrink = 0; basis = nil
        case "grow", "grow-0": grow = token == "grow" ? 1 : 0
        case "shrink", "shrink-0": shrink = token == "shrink" ? 1 : 0
        case "self-auto": alignSelf = nil
        case "content-stretch": stretchLines = true; content = .start
        default:
            let parts = token.split(separator: "-")
            let suffix = String(parts.last ?? "")
            if token.hasPrefix("items-"), let value = alignment(suffix) { align = value }
            else if token.hasPrefix("self-"), let value = alignment(suffix) { alignSelf = value }
            else if token.hasPrefix("justify-"), let value = justification(suffix) { justify = value }
            else if token.hasPrefix("content-"), let value = justification(suffix) { content = value; stretchLines = false }
            else if token.hasPrefix("gap-") || token.hasPrefix("gap-x-") || token.hasPrefix("gap-y-") {
                guard let value = Double(suffix), value >= 0, value <= 999, value * 2 == (value * 2).rounded() else { return false }
                if token.hasPrefix("gap-x-") { gapX = value * 4 }
                else if token.hasPrefix("gap-y-") { gapY = value * 4 }
                else { gapX = value * 4; gapY = value * 4 }
            } else {
                let prefixes = ["min-w-", "min-h-", "max-w-", "max-h-", "basis-", "w-", "h-"]
                guard let prefix = prefixes.first(where: token.hasPrefix) else { return false }
                let raw = String(token.dropFirst(prefix.count)), value = length(raw)
                guard value != nil || raw == "auto" || (raw == "none" && prefix.hasPrefix("max")) else { return false }
                switch prefix { case "w-": width = value; case "h-": height = value; case "min-w-": minWidth = value; case "min-h-": minHeight = value; case "max-w-": maxWidth = value; case "max-h-": maxHeight = value; default: basis = value }
            }
        }
        return true
    }
}

public enum FlexLayout {
    public struct Item: Sendable {
        public let basis, grow, shrink, minMain, maxMain: Double
        public let align: FlexAlign?
        public init(basis: Double, grow: Double = 0, shrink: Double = 1, minMain: Double = 0, maxMain: Double = .infinity, align: FlexAlign? = nil) {
            self.basis = basis; self.grow = grow; self.shrink = shrink; self.minMain = minMain; self.maxMain = maxMain; self.align = align
        }
    }
    public struct Config: Sendable {
        public var mainLimit: Double?, exactMain = false, crossLimit: Double?, exactCross = false, wrap = false
        public var mainGap = 0.0, crossGap = 0.0, align: FlexAlign = .stretch, justify: FlexJustify = .start, content: FlexJustify = .start
        public var stretchLines = true, reverseMain = false, reverseCross = false
        public init() {}
    }
    public struct Box: Sendable, Equatable { public let main, cross, mainSize, crossSize: Double }
    public struct Result: Sendable { public let mainSize, crossSize: Double; public let boxes: [Box] }

    public static func layout(items: [Item], config: Config, measureCross: (Int, Double) -> Double) -> Result {
        return SharedLayout.layout(items:items,config:config,measure:measureCross)
    }
}
