import Foundation
import ReloCore

public enum ComponentServices {
    /// Pure, bounded queue reducer. IDs belong to the caller; repeated IDs replace
    /// content without restarting the timer of an already mounted notification.
    public static func toastPush(_ input: JSONValue) throws -> JSONValue {
        let args = try arguments(input, allowed: ["value", "item"])
        var rows = try toastRows(args["value"] ?? .array([]))
        guard let item = args["item"]?.object else { throw ReloError(message: "Toast item must be a record") }
        let normalized = try toastItem(item)
        if let index = rows.firstIndex(where: { $0["id"] == normalized["id"] }) { rows[index] = normalized }
        else { guard rows.count < 64 else { throw ReloError(code: "limitExceeded", message: "Toast queue limit") }; rows.append(normalized) }
        return toastProjection(rows)
    }
    public static func toastRemove(_ input: JSONValue) throws -> JSONValue {
        let args = try arguments(input, allowed: ["value", "id", "ids"])
        guard (args["id"] == nil) != (args["ids"] == nil) else { throw ReloError(message: "Provide id or ids") }
        let ids: [JSONValue]
        if let id = args["id"] { ids = [id] }
        else { guard let values = args["ids"]?.array, values.count <= 64 else { throw ReloError(code: "limitExceeded", message: "Toast removal limit") }; ids = values }
        let keys = Set(try ids.map(identifier))
        return toastProjection(try toastRows(args["value"] ?? .array([])).filter { !keys.contains(try identifier($0["id"]!)) })
    }
    private static func toastItem(_ item: JSONRecord) throws -> JSONRecord {
        guard Set(item.keys).isSubset(of: ["id", "title", "description", "duration", "active"]), let id = item["id"] else { throw ReloError(message: "Invalid toast item") }; _ = try identifier(id)
        let title = try optionalString(item, "title") ?? "", description = try optionalString(item, "description") ?? ""
        guard title.utf8.count <= 1_024, description.utf8.count <= 4_096 else { throw ReloError(code: "limitExceeded", message: "Toast text limit") }
        let duration = item["duration"]?.number ?? 5_000
        guard item["duration"] == nil || item["duration"]?.number != nil, duration.isFinite, (0...60_000).contains(duration), item["active"] == nil || item["active"]?.bool != nil else { throw ReloError(message: "Invalid toast duration or active flag") }
        return ["id": id, "title": .string(title), "description": .string(description), "duration": .number(duration)]
    }
    private static func toastRows(_ value: JSONValue) throws -> [JSONRecord] {
        guard let items = value.array, items.count <= 64 else { throw ReloError(code: "limitExceeded", message: "Toast queue limit") }
        var ids = Set<String>()
        return try items.map { item in
            guard let object = item.object else { throw ReloError(message: "Invalid toast row") }; let row = try toastItem(object)
            guard ids.insert(try identifier(row["id"]!)).inserted else { throw ReloError(message: "Duplicate toast ID") }; return row
        }
    }
    private static func toastProjection(_ rows: [JSONRecord]) -> JSONValue { .array(rows.enumerated().map { index, row in var row = row; row["active"] = .bool(index < 3); return .object(row) }) }
    public static func calendarPage(_ input: JSONValue) throws -> JSONValue {
        let args = try arguments(input, allowed: ["month", "locale", "weekStart", "today", "min", "max"])
        guard let month = args["month"]?.string else { throw ReloError(message: "Calendar month is required") }
        let locale = try optionalString(args, "locale") ?? "en_US"
        guard locale.utf8.count <= 64, locale.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { throw ReloError(message: "Invalid calendar locale") }
        guard args["weekStart"] == nil || args["weekStart"]?.number != nil else { throw ReloError(message: "Invalid weekStart type") }
        let weekStart = args["weekStart"]?.number ?? 0
        guard (0...6).contains(weekStart), weekStart.rounded() == weekStart else { throw ReloError(message: "weekStart must be 0...6") }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!; calendar.locale = Locale(identifier: locale)
        let first = try date(month + "-01", calendar: calendar)
        guard (2...9997).contains(calendar.component(.year, from: first)) else { throw ReloError(message: "Calendar month boundary (years 2...9997)") }
        let minimum = try optionalString(args, "min").map { try date($0, calendar: calendar) }
        let maximum = try optionalString(args, "max").map { try date($0, calendar: calendar) }
        if let minimum, let maximum, minimum > maximum { throw ReloError(message: "Invalid calendar limits") }
        let today = try optionalString(args, "today")
        if let today { _ = try date(today, calendar: calendar) }
        let weekday = calendar.component(.weekday, from: first) - 1
        let offset = (weekday - Int(weekStart) + 7) % 7
        guard let begin = calendar.date(byAdding: .day, value: -offset, to: first), let previous = calendar.date(byAdding: .month, value: -1, to: first), let next = calendar.date(byAdding: .month, value: 1, to: first) else { throw ReloError(message: "Calendar boundary") }
        let label = DateFormatter(); label.calendar = calendar; label.locale = calendar.locale; label.timeZone = calendar.timeZone; label.dateFormat = "MMMM yyyy"
        let dayLabel = DateFormatter(); dayLabel.calendar = calendar; dayLabel.locale = calendar.locale; dayLabel.timeZone = calendar.timeZone; dayLabel.dateStyle = .full
        let symbols = label.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let headings: [JSONValue] = (0..<7).map { .object(["id": .number(Double($0)), "label": .string(symbols[($0 + Int(weekStart)) % 7])]) }
        let days: [JSONValue] = try (0..<42).map { index in
            guard let day = calendar.date(byAdding: .day, value: index, to: begin) else { throw ReloError(message: "Calendar boundary") }
            let key = iso(day, calendar: calendar)
            return .object(["id": .string(key), "date": .string(key), "text": .string(String(calendar.component(.day, from: day))), "label": .string(dayLabel.string(from: day)), "outside": .bool(calendar.component(.month, from: day) != calendar.component(.month, from: first)), "today": .bool(key == today), "disabled": .bool(minimum.map { day < $0 } == true || maximum.map { day > $0 } == true)])
        }
        let previousEnd = calendar.date(byAdding: .day, value: -1, to: first)!
        let canPrevious = calendar.component(.year, from: previous) >= 2 && minimum.map { previousEnd >= $0 } != false
        let canNext = calendar.component(.year, from: next) <= 9997 && maximum.map { next <= $0 } != false
        return .object(["month": .string(month), "title": .string(label.string(from: first)), "previousMonth": .string(String(iso(previous, calendar: calendar).prefix(7))), "nextMonth": .string(String(iso(next, calendar: calendar).prefix(7))), "canPrevious": .bool(canPrevious), "canNext": .bool(canNext), "weekdays": .array(headings), "days": .array(days)])
    }
    public static func select(_ input: JSONValue) throws -> JSONValue {
        let args = try arguments(input, allowed: ["value", "item", "mode", "required"])
        guard let item = args["item"] else { throw ReloError(message: "Selection item must be an ID") }; _ = try identifier(item)
        guard args["required"] == nil || args["required"]?.bool != nil else { throw ReloError(message: "Invalid required type") }
        let value = args["value"] ?? .null, mode = try optionalString(args, "mode") ?? "single"
        if mode == "single", value != .null { _ = try identifier(value) }
        if mode == "single" { return value == item && args["required"]?.bool != true ? .null : item }
        if mode == "multiple" {
            guard var items = value.array, items.count <= 256 else { throw ReloError(message: "Multiple selection requires a bounded list") }
            let ids = try items.map(identifier); guard Set(ids).count == ids.count else { throw ReloError(message: "Duplicate selection IDs") }
            if let index = items.firstIndex(of: item) { if args["required"]?.bool != true || items.count > 1 { items.remove(at: index) } } else { guard items.count < 256 else { throw ReloError(code: "limitExceeded", message: "Selection limit") }; items.append(item) }
            return .array(items)
        }
        if mode == "range" {
            guard let date = item.string else { throw ReloError(message: "Range selection requires a date") }
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            _ = try self.date(date, calendar: calendar)
            let range = value.object, start = range?["start"]?.string, end = range?["end"]?.string
            guard value == .null || range != nil && Set(range!.keys).isSubset(of: ["start", "end"]) else { throw ReloError(message: "Invalid range record") }
            if let range { let start = try optionalString(range, "start"), end = try optionalString(range, "end"); if let start { _ = try self.date(start, calendar: calendar) }; if let end { _ = try self.date(end, calendar: calendar); guard let start, start <= end else { throw ReloError(message: "Invalid selected range") } } }
            if let start, end == nil { return .object(["start": .string(min(start, date)), "end": .string(max(start, date))]) }
            return .object(["start": .string(date), "end": .null])
        }
        throw ReloError(message: "Unknown selection mode")
    }
    public static func query(_ input: JSONValue) throws -> JSONValue {
        let args = try arguments(input, allowed: ["query", "items", "locale"])
        guard let query = args["query"]?.string, query.utf8.count <= 1_024, let items = args["items"]?.array, items.count <= 5_000 else { throw ReloError(code: "limitExceeded", message: "Query size limit") }
        let localeID = try optionalString(args, "locale") ?? "en_US"
        guard localeID.utf8.count <= 64, localeID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { throw ReloError(message: "Invalid query locale") }
        let locale = Locale(identifier: localeID)
        let needle = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
        var rows: [(Int, Int, JSONValue)] = []
        var ids = Set<String>()
        for (index, item) in items.enumerated() {
            guard let itemObject = item.object, itemObject["id"] != nil, let title = itemObject["label"]?.string, title.utf8.count <= 1_024 else { throw ReloError(message: "Invalid query item") }
            guard ids.insert(try identifier(itemObject["id"]!)).inserted else { throw ReloError(message: "Duplicate query ID") }
            if let keywords = itemObject["keywords"] { guard let list = keywords.array, list.count <= 64, list.allSatisfy({ $0.string != nil }) else { throw ReloError(message: "Invalid query keywords") } }
            let keywords = itemObject["keywords"]?.array?.compactMap(\.string).joined(separator: " ") ?? ""
            guard keywords.utf8.count <= 4_096 else { throw ReloError(message: "Query keywords limit") }
            let haystack = (title + " " + keywords).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            if needle.isEmpty || haystack.contains(needle) { rows.append((needle.isEmpty || haystack.hasPrefix(needle) ? 0 : 1, index, item)) }
        }
        return .array(rows.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2))
    }
    private static func arguments(_ input: JSONValue, allowed: Set<String>) throws -> JSONRecord {
        guard let args = input.object, Set(args.keys).isSubset(of: allowed) else { throw ReloError(message: "Unknown component action arguments") }; return args
    }
    private static func optionalString(_ args: JSONRecord, _ name: String) throws -> String? {
        guard let value = args[name], value != .null else { return nil }
        guard let string = value.string else { throw ReloError(message: "Expected string: \(name)") }; return string
    }
    private static func identifier(_ value: JSONValue) throws -> String {
        if let string = value.string, string.utf8.count <= 256 { return "s:" + string.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".") }
        if let number = value.number, number.isFinite { return "n:" + String(number == 0 ? 0 : number) }
        throw ReloError(message: "Invalid component item ID")
    }
    private static func date(_ string: String, calendar: Calendar) throws -> Date {
        guard string.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else { throw ReloError(message: "Expected ISO calendar date") }
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard (1...9998).contains(parts[0]), let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])), iso(date, calendar: calendar) == string else { throw ReloError(message: "Invalid calendar date") }; return date
    }
    private static func iso(_ date: Date, calendar: Calendar) -> String { let parts = calendar.dateComponents([.year, .month, .day], from: date); return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!) }
}

public enum ReloUIComponents {
    @MainActor public static func install(into runtime: ReloRuntime) {
        runtime.action("uiCalendar.page") { try ComponentServices.calendarPage($0) }
        runtime.action("uiSelection.change") { try ComponentServices.select($0) }
        runtime.action("uiQuery.match") { try ComponentServices.query($0) }
        runtime.action("uiToast.push") { try ComponentServices.toastPush($0) }
        runtime.action("uiToast.remove") { try ComponentServices.toastRemove($0) }
        #if canImport(UIKit)
        if let runtime = runtime as? ViewRuntime { installViews(into: runtime) }
        #endif
    }
}

#if canImport(UIKit)
import ReloUIKit
#endif
