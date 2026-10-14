import Foundation
@testable import ReloCore

// Frozen parity oracle; excluded from the distributed SDK.
extension FlexLayout {
    static func legacyLayout(items: [Item], config: Config, measureCross: (Int, Double) -> Double) -> Result {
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
