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

    public static func parse(_ classes: String) -> LayoutStyle { SharedLayout.style(classes) }
    public static func accepts(_ token: String) -> Bool { SharedLayout.accepts(token) }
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
