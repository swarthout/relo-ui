import XCTest
import ReloUIComponents
import ReloCore

final class ServiceTests: XCTestCase {
    func testToastQueueAdvancesAndRejectsInvalidInput() throws {
        var queue: JSONValue = .array([])
        for index in 0..<4 { queue = try ComponentServices.toastPush(.object(["value": queue, "item": .object(["id": .number(Double(index)), "title": .string("Saved")])])) }
        XCTAssertEqual(queue.array!.map { $0.object!["active"]! }, [.bool(true), .bool(true), .bool(true), .bool(false)])
        queue = try ComponentServices.toastRemove(.object(["value": queue, "id": .number(0)]))
        XCTAssertTrue(queue.array!.allSatisfy { $0.object!["active"] == .bool(true) })
        XCTAssertThrowsError(try ComponentServices.toastPush(.object(["item": .object(["id": .string("a"), "duration": .string("fast")])])) )
        XCTAssertThrowsError(try ComponentServices.toastRemove(.object(["value": .array([queue.array![0], queue.array![0]]), "id": .number(1)])))
    }
    func testStrictActionTypesAndBoundaries() throws {
        for invalid in [JSONValue.string("Monday"), .number(1.5), .bool(true)] { XCTAssertThrowsError(try ComponentServices.calendarPage(.object(["month": .string("2024-02"), "weekStart": invalid]))) }
        XCTAssertThrowsError(try ComponentServices.select(.object(["mode": .string("multiple"), "value": .array([.string("a"), .string("a")]), "item": .string("b")])))
        XCTAssertThrowsError(try ComponentServices.select(.object(["mode": .string("range"), "value": .object(["start": .string("2026-10-08"), "end": .string("2026-10-04")]), "item": .string("2026-10-09")])))
        XCTAssertThrowsError(try ComponentServices.query(.object(["query": .string(""), "items": .array([.object(["id": .string("a"), "label": .string("A"), "keywords": .array([.number(1)])])])])))
    }
    func testLeapMonthAndWeekStart() throws {
        let page = try ComponentServices.calendarPage(.object(["month": .string("2024-02"), "weekStart": .number(1), "today": .string("2024-02-29")])).object!
        XCTAssertEqual(page["previousMonth"], .string("2024-01"))
        XCTAssertEqual(page["nextMonth"], .string("2024-03"))
        let days = page["days"]!.array!
        XCTAssertEqual(days.count, 42)
        XCTAssertEqual(days.first?.object?["id"], .string("2024-01-29"))
        XCTAssertEqual(days.first { $0.object?["id"] == .string("2024-02-29") }?.object?["today"], .bool(true))
        XCTAssertThrowsError(try ComponentServices.calendarPage(.object(["month": .string("2024-13")])))
        XCTAssertThrowsError(try ComponentServices.calendarPage(.object(["month": .string("2024-02"), "weekStart": .number(7)])))
    }
    func testRangeAndMultipleSelection() throws {
        let first = try ComponentServices.select(.object(["mode": .string("range"), "value": .null, "item": .string("2026-10-08")]))
        let second = try ComponentServices.select(.object(["mode": .string("range"), "value": first, "item": .string("2026-10-04")]))
        XCTAssertEqual(second, .object(["start": .string("2026-10-04"), "end": .string("2026-10-08")]))
        XCTAssertEqual(try ComponentServices.select(.object(["mode": .string("multiple"), "value": .array([.string("a")]), "item": .string("a")])), .array([]))
        XCTAssertThrowsError(try ComponentServices.select(.object(["mode": .string("range"), "item": .string("2026-02-30")])))
    }
    func testQueryNormalizationAndStableRanking() throws {
        let items: JSONValue = .array([.object(["id": .string("1"), "label": .string("Cafe Latte")]), .object(["id": .string("2"), "label": .string("Café")]), .object(["id": .string("3"), "label": .string("Tea")])])
        let result = try ComponentServices.query(.object(["query": .string("CAFE"), "items": items])).array!
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].object?["id"], .string("1"))
        XCTAssertThrowsError(try ComponentServices.query(.object(["query": .string(""), "items": items, "unexpected": .bool(true)])))
    }
}
