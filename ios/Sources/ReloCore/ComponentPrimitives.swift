import Foundation
import ReloRustInternal

/// A portable, scoped theme. Dictionaries contain values, never executable CSS.
public struct DocumentTheme: Sendable, Equatable {
    public var motion: MotionPolicy = .system
    public var colors: JSONRecord = [:]
    public var radii: JSONRecord = [:]
    public var fonts: JSONRecord = [:]
    public var recipes: JSONRecord = [:]
    public init() {}
    private var rustValue:JSONValue {.object(["colors":.object(colors),"radii":.object(radii),"fonts":.object(fonts),"recipes":.object(recipes)])}
    public func merging(_ value: JSONRecord) throws -> DocumentTheme {
#if RELO_LEGACY_CORE
        return try legacyMerging(value)
#else
        let v=try StrictJSON.decode(Data(rustCall {try mergeTheme(themeJson:rustString(rustValue),tokensJson:rustString(.object(value)))}.utf8)).object!
        var result=DocumentTheme();result.colors=v["colors"]!.object!;result.radii=v["radii"]!.object!;result.fonts=v["fonts"]!.object!;result.recipes=v["recipes"]!.object!;return result
#endif
    }
    func legacyMerging(_ value:JSONRecord) throws -> DocumentTheme {
        guard Set(value.keys).isSubset(of: ["colors", "radii", "fonts", "recipes"]), value.count <= 4 else { try fail("Unknown theme field") }
        var result = self
        for (family, entries) in value {
            guard let entries = entries.object, entries.count <= 128 else { try fail("Invalid/bounded theme dictionary") }
            for (name, item) in entries {
                guard name.range(of: #"^[a-z][a-z0-9-]{0,63}$"#, options: .regularExpression) != nil else { try fail("Invalid theme token name") }
                switch family {
                case "colors":
                    let variants = item.object ?? ["light": item, "dark": item]
                    guard Set(variants.keys).isSubset(of: ["light", "dark"]), !variants.isEmpty else { try fail("Invalid theme color traits") }
                    for (_, color) in variants { guard let color = color.string, color.range(of: #"^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$"#, options: .regularExpression) != nil else { try fail("Expected hex theme color") } }
                    result.colors[name] = .object(variants)
                case "radii", "fonts":
                    guard let number = item.number, number.isFinite, (0...256).contains(number), family != "fonts" || number >= 8 else { try fail("Invalid theme geometry") }
                    if family == "radii" { result.radii[name] = item } else { result.fonts[name] = item }
                case "recipes":
                    guard let buckets = item.object, !buckets.isEmpty, Set(buckets.keys).isSubset(of: ["base", "selected", "expanded", "pressed", "focused", "invalid", "disabled"]) else { try fail("Invalid recipe states") }
                    for (_, fields) in buckets { _ = try recipeClasses(fields) }
                    result.recipes[name] = item
                default: try fail("Unknown theme field")
                }
            }
        }
        return result
    }
    public func expand(_ classes: String, control: Bool = true) throws -> String {
#if RELO_LEGACY_CORE
        return try legacyExpand(classes,control:control)
#else
        return try rustCall {try expandTheme(themeJson:rustString(rustValue),classes:classes,control:control)}
#endif
    }
    func legacyExpand(_ classes:String,control:Bool=true) throws -> String {
        var bases: [String] = [], utilities: [String] = [], states: [String] = []
        for token in classes.split(whereSeparator: \.isWhitespace).map(String.init) {
            if let recipe = recipes[token]?.object {
                if let base = recipe["base"] { bases.append(try recipeClasses(base)) }
                for state in ["selected", "expanded", "pressed", "focused", "invalid", "disabled"] {
                    if control, let bucket = recipe[state] { states += try recipeClasses(bucket).split(whereSeparator: \.isWhitespace).map { "\(state):\($0)" } }
                }
            } else { utilities.append(token) }
        }
        // Explicit state utilities follow the recipe's state buckets.
        return (bases + states + utilities).joined(separator: " ")
    }
    func validateTokens(_ classes: String) throws {
        for full in classes.split(whereSeparator: \.isWhitespace).map(String.init) {
            let token = full.split(separator: ":").last.map(String.init) ?? full
            for prefix in ["text-", "bg-", "border-", "rounded-", "font-"] where token.hasPrefix(prefix + "rc-") {
                let name = String(token.dropFirst(prefix.count))
                let exists = prefix == "rounded-" ? radii[name] != nil : prefix == "font-" ? fonts[name] != nil : colors[name] != nil
                guard exists else { try fail("Undefined scoped token: \(name)") }
            }
            if token.hasPrefix("rc-") && recipes[token] == nil { try fail("Undefined scoped recipe: \(token)") }
        }
    }
}

private func recipeClasses(_ value: JSONValue) throws -> String {
    guard let fields = value.object, fields.count <= 12 else { try fail("Recipe must be a bounded property map") }
    var classes: [String] = []
    for key in fields.keys.sorted() {
        let value = fields[key]!
        switch key {
        case "foreground", "background", "borderColor", "radius", "font":
            guard let name = value.string, name.range(of: #"^[a-z][a-z0-9-]{0,63}$"#, options: .regularExpression) != nil else { try fail("Recipe token must be a name") }
            let prefix = ["foreground":"text", "background":"bg", "borderColor":"border", "radius":"rounded", "font":"font"][key]!
            classes.append("\(prefix)-\(name)")
        case "opacity":
            guard let number = value.number, (0...1).contains(number), number.isFinite else { try fail("Invalid recipe opacity") }
            classes.append("opacity-\(Int((number * 100).rounded()))")
        case "borderWidth":
            guard let number = value.number, [0, 1, 2].contains(number) else { try fail("Invalid recipe border width") }
            classes.append(number == 1 ? "border" : "border-\(Int(number))")
        case "weight":
            guard let weight = value.string, ["normal", "medium", "semibold", "bold"].contains(weight) else { try fail("Invalid recipe font weight") }
            classes.append("font-\(weight)")
        default: try fail("Unknown recipe property: \(key)")
        }
    }
    return classes.joined(separator: " ")
}

@MainActor func validatePrimitive(_ tag: String, _ values: [String: JSONValue]) throws {
    func number(_ name: String, default fallback: Double) throws -> Double {
        let number = values[name]?.number ?? fallback
        guard number.isFinite else { try fail("Invalid \(tag).\(name)") }; return number
    }
    func choice(_ name: String, _ choices: [String]) throws {
        if let value = values[name]?.string, !choices.contains(value) { try fail("Invalid \(tag).\(name)") }
    }
    try choice("semantics", ["none", "heading", "table", "row", "cell", "columnHeader", "rowHeader"])
    if tag == "Column", values["columns"] != nil { guard values["semantics"]?.string == "table", (1...32).contains(try number("columns", default: 3)) else { try fail("Columns require bounded table scope") } }
    if tag == "Icon" {
        guard (values["name"] != nil) != (values["paths"] != nil) else { try fail("Icon requires exactly one of name or paths") }
        if let paths = values["paths"]?.array {
            guard paths.allSatisfy({ $0.string != nil }) else { try fail("Icon paths must be strings") }
            _ = try IconGeometry.cached(paths.compactMap(\.string))
            if let box = values["viewBox"]?.array {
                guard box.count == 4, box.allSatisfy({ $0.number.map { $0.isFinite && abs($0) <= 4_096 } == true }), box[2].number! >= 1, box[3].number! >= 1 else { try fail("Invalid icon viewBox") }
            }
            guard (0...32).contains(try number("strokeWidth", default: 2)) else { try fail("Icon stroke width limit") }
            try choice("fill", ["none", "currentColor"]); try choice("stroke", ["none", "currentColor"])
            try choice("lineCap", ["round", "butt", "square"]); try choice("lineJoin", ["round", "miter", "bevel"])
            try choice("fillRule", ["nonzero", "evenodd"])
        } else if values.keys.contains(where: { ["viewBox", "strokeWidth", "fill", "stroke", "lineCap", "lineJoin", "fillRule"].contains($0) }) { try fail("Path appearance requires paths") }
    }
    if tag == "View", let part = values["part"]?.string { guard part.utf8.count <= 64, part.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil else { try fail("Invalid layout part") } }
    if tag == "Image" { try choice("placeholder", ["default", "none"]) }
    if tag == "Theme", let tokens = values["tokens"]?.object { _ = try DocumentTheme().merging(tokens) }
    if tag == "Text" { try choice("live", ["off", "polite", "assertive"]) }
    if tag == "Grid" { guard (1...32).contains(try number("columns", default: 1)), (0...4096).contains(try number("gap", default: 0)) else { try fail("Grid geometry limit") } }
    if tag == "Popup" {
        try choice("mode", ["modal", "anchored", "edge", "notification"]); try choice("side", ["top", "bottom", "left", "right"])
        if let detents = values["detents"]?.array {
            let list = detents.compactMap(\.number), index = try number("detent", default: 0)
            guard values["mode"]?.string == "edge", ["bottom", "top"].contains(values["side"]?.string ?? "bottom"), (1...8).contains(list.count), list.count == detents.count, list.allSatisfy({ (0.1...1).contains($0) }), zip(list, list.dropFirst()).allSatisfy({ $0 < $1 }), index < Double(list.count) else { try fail("Invalid popup detents") }
        } else if values["detent"] != nil { try fail("Detent requires detents") }
        if values["mode"]?.string == "anchored", values["anchor"]?.string?.isEmpty != false { try fail("Anchored Popup requires a local anchor ref") }
    }
    if tag == "Checkable" { try choice("role", ["checkbox", "radio", "switch", "toggle"]); guard values["value"] == nil || values["value"] == .null || values["value"]?.bool != nil else { try fail("Checkable value must be boolean or null") } }
    if tag == "Pressable" { try choice("role", ["button", "link", "tab", "menuitem", "radio"]); try choice("orientation", ["horizontal", "vertical"]) }
    if tag == "SelectionGroup" { try choice("activation", ["automatic", "manual"]); try choice("mode", ["single", "multiple", "focus"]); try choice("orientation", ["horizontal", "vertical", "grid"]); guard (1...32).contains(try number("columns", default: 1)) else { try fail("Focus grid column limit") } }
    if tag == "Direction" { try choice("value", ["ltr", "rtl"]) }
    if ["TextField", "TextArea"].contains(tag) { try choice("presentation", ["labeled", "editor"]) }
    if tag == "Divider" { try choice("orientation", ["horizontal", "vertical"]) }
    if tag == "Gesture" { try choice("kind", ["longPress", "drag"]); guard (0...2).contains(try number("duration", default: 0.5)) else { try fail("Gesture duration limit") } }
    if tag == "Scroll" { try choice("pageExtent", ["content", "viewport"]); if values["pageExtent"]?.string == "viewport", values["paging"] != .bool(true) { try fail("Viewport pages require paging") }; try choice("follow", ["none", "end"]); if values["follow"]?.string == "end", values["axis"]?.string == "horizontal" { try fail("Follow requires vertical Scroll") } }
    if tag == "Scrollbar" { try choice("axis", ["horizontal", "vertical"]); guard (0...1).contains(try number("value", default: 0)), (0...1).contains(try number("thumbFraction", default: 1)), try number("thumbFraction", default: 1) > 0 else { try fail("Invalid scrollbar geometry") } }
    if tag == "Split" {
        try choice("orientation", ["horizontal", "vertical"])
        let minimum = try number("min", default: 10), maximum = try number("max", default: 90), value = try number("value", default: 50)
        guard minimum >= 0, maximum <= 100, minimum < maximum, (minimum...maximum).contains(value) else { try fail("Invalid splitter bounds/value") }
    }
    if tag == "Range" || tag == "Meter" {
        let minimum = try number("min", default: 0), maximum = try number("max", default: 100)
        guard minimum < maximum, abs(minimum) <= 1e6, abs(maximum) <= 1e6 else { try fail("Invalid range bounds") }
        if tag == "Range" {
            let step = try number("step", default: 1); guard step > 0, step <= maximum - minimum else { try fail("Invalid range step") }
            let list = values["value"]?.array ?? values["value"].map { [$0] } ?? [.number(minimum)]
            guard (1...2).contains(list.count), list.allSatisfy({ $0.number.map { $0.isFinite && (minimum...maximum).contains($0) } == true }) else { try fail("Invalid range value") }
            if list.count == 2, list[0].number! > list[1].number! { try fail("Range thumbs out of order") }
        } else if let value = values["value"], value != .null { guard let number = value.number, (minimum...maximum).contains(number) else { try fail("Invalid progress value") } }
    }
    if tag == "RichText", let runs = values["runs"]?.array {
        guard runs.count <= 512 else { try fail("RichText run limit", "limitExceeded") }
        for run in runs {
            guard let run = run.object, Set(run.keys).isSubset(of: ["text", "bold", "italic", "code", "url"]), run["text"]?.string != nil else { try fail("Invalid rich text run") }
            if let url = run["url"]?.string { guard let url = URL(string: url), ["https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { try fail("Unsafe rich text link") } }
            for name in ["bold", "italic", "code"] where run[name] != nil { guard run[name]?.bool != nil else { try fail("Invalid rich text flag") } }
        }
    }
}
