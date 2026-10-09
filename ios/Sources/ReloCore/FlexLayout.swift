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
        var style = LayoutStyle()
        for token in classes.split(whereSeparator: { $0.isWhitespace }).map(String.init) { _ = style.apply(token) }
        return style
    }
    public static func accepts(_ token: String) -> Bool { var style = LayoutStyle(); return style.apply(token) }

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
        guard !items.isEmpty else { return Result(mainSize: config.exactMain ? config.mainLimit ?? 0 : 0, crossSize: config.exactCross ? config.crossLimit ?? 0 : 0, boxes: []) }
        var lines: [[Int]] = [[]], used = 0.0
        for (index, item) in items.enumerated() {
            let size = min(max(item.basis, item.minMain), item.maxMain), addition = size + (lines.last!.isEmpty ? 0 : config.mainGap)
            if config.wrap, let limit = config.mainLimit, !lines.last!.isEmpty, used + addition > limit { lines.append([]); used = 0 }
            used += size + (lines.last!.isEmpty ? 0 : config.mainGap); lines[lines.count - 1].append(index)
        }
        let naturalMain:Double = lines.map { line -> Double in
            let bases:Double = line.reduce(0.0) { total,index in
                let item=items[index]
                return total + min(max(item.basis,item.minMain),item.maxMain)
            }
            return bases + config.mainGap * Double(max(0,line.count-1))
        }.max() ?? 0.0
        let main = config.exactMain ? config.mainLimit ?? naturalMain : min(naturalMain, config.mainLimit ?? naturalMain)
        var sizes = Array(repeating: 0.0, count: items.count), crosses = sizes
        var lineCrosses = lines.map { line -> Double in
            let resolved = distribute(line.map { items[$0] }, available: max(0, main - config.mainGap * Double(max(0, line.count - 1))))
            for (position, index) in line.enumerated() { sizes[index] = resolved[position]; crosses[index] = max(0, measureCross(index, resolved[position])) }
            return line.map { crosses[$0] }.max() ?? 0
        }
        let naturalCross = lineCrosses.reduce(0, +) + config.crossGap * Double(max(0, lines.count - 1))
        let cross = config.exactCross ? config.crossLimit ?? naturalCross : min(naturalCross, config.crossLimit ?? naturalCross)
        if !config.wrap && lines.count == 1 { lineCrosses[0] = max(lineCrosses[0], cross) }
        else if config.stretchLines, cross > naturalCross { let extra = (cross - naturalCross) / Double(lines.count); lineCrosses.indices.forEach { lineCrosses[$0] += extra } }
        let (crossStart, crossExtra) = spacing(config.content, free: max(0, cross - lineCrosses.reduce(0, +) - config.crossGap * Double(max(0, lines.count - 1))), count: lines.count)
        var crossCursor = crossStart, boxes = Array<Box?>(repeating: nil, count: items.count)
        for (lineIndex, line) in lines.enumerated() {
            let free = max(0, main - line.reduce(0) { $0 + sizes[$1] } - config.mainGap * Double(max(0, line.count - 1)))
            let (start, extra) = spacing(config.justify, free: free, count: line.count); var cursor = start
            for index in line {
                let alignment = items[index].align ?? config.align, itemCross = alignment == .stretch ? lineCrosses[lineIndex] : crosses[index]
                let offset = alignment == .center ? (lineCrosses[lineIndex] - itemCross) / 2 : alignment == .end ? lineCrosses[lineIndex] - itemCross : 0
                let mainPosition = config.reverseMain ? main - cursor - sizes[index] : cursor
                let crossPosition = config.reverseCross ? cross - crossCursor - offset - itemCross : crossCursor + offset
                boxes[index] = Box(main: mainPosition, cross: crossPosition, mainSize: sizes[index], crossSize: itemCross)
                cursor += sizes[index] + config.mainGap + extra
            }
            crossCursor += lineCrosses[lineIndex] + config.crossGap + crossExtra
        }
        return Result(mainSize: main, crossSize: cross, boxes: boxes.compactMap { $0 })
    }

    private static func distribute(_ items: [Item], available: Double) -> [Double] {
        var sizes = items.map { min(max($0.basis, $0.minMain), $0.maxMain) }, frozen = Array(repeating: false, count: items.count)
        let growing = available > sizes.reduce(0, +)
        for _ in 0...items.count {
            let free = available - sizes.reduce(0, +); if abs(free) < 0.0001 { return sizes }
            let weights = items.indices.map { frozen[$0] ? 0 : growing ? items[$0].grow : items[$0].shrink * items[$0].basis }, total = weights.reduce(0, +)
            if total == 0 { return sizes }
            let proposals = items.indices.map { sizes[$0] + free * weights[$0] / total }; var constrained = false
            for index in items.indices where !frozen[index] && weights[index] > 0 {
                let clamped = min(max(proposals[index], items[index].minMain), items[index].maxMain)
                if clamped != proposals[index] { sizes[index] = clamped; frozen[index] = true; constrained = true }
            }
            if !constrained { return proposals }
        }
        return sizes
    }
    private static func spacing(_ value: FlexJustify, free: Double, count: Int) -> (Double, Double) {
        switch value { case .start: (0,0); case .center: (free/2,0); case .end: (free,0); case .between: (0,count > 1 ? free/Double(count-1) : 0); case .around: count > 0 ? (free/Double(count)/2,free/Double(count)) : (0,0); case .evenly: (free/Double(count+1),free/Double(count+1)) }
    }
}
