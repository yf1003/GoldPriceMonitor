import Foundation
import GoldMonitorCore
import XCTest

final class GoldMonitorCoreTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testQuoteConvertsBothUnitsAndReadsFractionalTimestamp() throws {
        let quote = try decodeQuote(price: "24882.78144", rate: "6.22069536", timestamp: "2027-01-15T08:00:00.250Z")

        XCTAssertEqual(quote.price(in: .usd), 4_000)
        XCTAssertEqual(quote.price(in: .cny), 800)
        XCTAssertEqual(quote.exchangeRate, Decimal(string: "6.22069536"))
        XCTAssertEqual(quote.updatedAt, start.addingTimeInterval(0.25))
    }

    func testQuoteRejectsInvalidNumbersAndTimestamp() throws {
        XCTAssertThrowsError(try decodeQuote(price: "0", rate: "7", timestamp: "2027-01-15T08:00:00Z"))
        XCTAssertThrowsError(try decodeQuote(price: "24500", rate: "0", timestamp: "2027-01-15T08:00:00Z"))
        XCTAssertThrowsError(try decodeQuote(price: "24500", rate: "-7", timestamp: "2027-01-15T08:00:00Z"))
        XCTAssertThrowsError(try decodeQuote(price: "24500", rate: "7", timestamp: "yesterday"))
    }

    func testAlertSequenceUsesInclusiveCNYBounds() throws {
        var rule = try MonitorRule(unit: .cny, target: 800, difference: 30, quote: quote(cnyPerGram: 850), now: start)

        XCTAssertEqual(rule.lowerBound, 770)
        XCTAssertEqual(rule.upperBound, 830)
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 830, after: 10), now: time(10)), .entered)
        XCTAssertNil(try rule.observe(quote(cnyPerGram: 800, after: 309), now: time(309)))
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 770, after: 310), now: time(310)), .reminder)
        XCTAssertNil(try rule.observe(quote(cnyPerGram: 770, after: 310), now: time(310)))
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 769, after: 311), now: time(311)), .left)
        XCTAssertNil(rule.nextReminderAt)
        XCTAssertNil(try rule.observe(quote(cnyPerGram: 768, after: 312), now: time(312)))
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 770, after: 313), now: time(313)), .entered)
        XCTAssertEqual(rule.nextReminderAt, time(613))
    }

    func testUSDRuleWithZeroDifferenceOnlyMatchesTheTarget() throws {
        let startingQuote = try quote(cnyPerTroyOunce: 27_993)
        var rule = try MonitorRule(unit: .usd, target: 4_000, difference: 0, quote: startingQuote, now: start)

        XCTAssertEqual(rule.lowerBound, 4_000)
        XCTAssertEqual(rule.upperBound, 4_000)
        XCTAssertNil(try rule.observe(quote(cnyPerTroyOunce: 28_007, after: 30), now: time(30)))
        XCTAssertEqual(try rule.observe(quote(cnyPerTroyOunce: 28_000, after: 60), now: time(60)), .entered)
    }

    func testAddingRuleRequiresValidRangeAndFreshOutsideQuote() throws {
        let inside = try quote(cnyPerGram: 770)
        let outside = try quote(cnyPerGram: 850)
        XCTAssertThrowsError(try MonitorRule(unit: .cny, target: 800, difference: 30, quote: nil, now: start)) {
            XCTAssertEqual($0 as? MonitorRule.ValidationError, .quoteUnavailable)
        }
        XCTAssertThrowsError(try MonitorRule(unit: .cny, target: 800, difference: 30, quote: outside, now: time(121))) {
            XCTAssertEqual($0 as? MonitorRule.ValidationError, .staleQuote)
        }
        XCTAssertThrowsError(try MonitorRule(unit: .cny, target: 800, difference: 30, quote: inside, now: start)) {
            XCTAssertEqual($0 as? MonitorRule.ValidationError, .alreadyInside)
        }
        XCTAssertThrowsError(try MonitorRule(unit: .cny, target: 800, difference: -30, quote: outside, now: start)) {
            XCTAssertEqual($0 as? MonitorRule.ValidationError, .invalidRange)
        }
        let largest = Decimal.greatestFiniteMagnitude
        XCTAssertThrowsError(try MonitorRule(unit: .cny, target: largest, difference: largest, quote: outside, now: start)) {
            XCTAssertEqual($0 as? MonitorRule.ValidationError, .invalidRange)
        }
    }

    func testStaleAndFutureQuotesPreserveState() throws {
        let outside = try quote(cnyPerGram: 850)
        let inside = try quote(cnyPerGram: 800, after: 30)
        var rule = try MonitorRule(unit: .cny, target: 800, difference: 30, quote: outside, now: start)

        XCTAssertNil(rule.observe(inside, now: start))
        XCTAssertFalse(rule.isInside)
        XCTAssertEqual(rule.observe(inside, now: time(30)), .entered)
        XCTAssertNil(rule.observe(outside, now: time(125)))
        XCTAssertNil(rule.observe(inside, now: time(330)))
        XCTAssertTrue(rule.isInside)
        XCTAssertEqual(rule.nextReminderAt, time(330))
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 800, after: 331), now: time(331)), .reminder)
    }

    func testRuleRestartRetainsEntryAndSchedulesFromActualReminderTime() throws {
        let outside = try quote(cnyPerGram: 850)
        var rule = try MonitorRule(unit: .cny, target: 800, difference: 30, quote: outside, now: start)
        XCTAssertEqual(try rule.observe(quote(cnyPerGram: 800, after: 30), now: time(30)), .entered)

        let saved = try JSONEncoder().encode(rule)
        var restored = try JSONDecoder().decode(MonitorRule.self, from: saved)
        XCTAssertEqual(restored.id, rule.id)
        XCTAssertEqual(restored.lowerBound, rule.lowerBound)
        XCTAssertEqual(restored.upperBound, rule.upperBound)
        XCTAssertTrue(restored.isInside)
        XCTAssertEqual(restored.nextReminderAt, time(330))
        XCTAssertNil(try restored.observe(quote(cnyPerGram: 800, after: 329), now: time(329)))
        XCTAssertEqual(try restored.observe(quote(cnyPerGram: 800, after: 365), now: time(365)), .reminder)
        XCTAssertEqual(restored.nextReminderAt, time(665))
        XCTAssertNil(try restored.observe(quote(cnyPerGram: 800, after: 366), now: time(366)))
    }

    private func time(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    private func quote(cnyPerGram: Decimal, after seconds: TimeInterval = 0) throws -> GoldQuote {
        let gramsPerTroyOunce = try XCTUnwrap(Decimal(string: "31.1034768"))
        return try quote(cnyPerTroyOunce: cnyPerGram * gramsPerTroyOunce, after: seconds)
    }

    private func quote(cnyPerTroyOunce: Decimal, after seconds: TimeInterval = 0) throws -> GoldQuote {
        try decodeQuote(price: cnyPerTroyOunce.description, rate: "7", timestamp: time(seconds).formatted(.iso8601))
    }

    private func decodeQuote(price: String, rate: String, timestamp: String) throws -> GoldQuote {
        let json = """
        {"symbol":"XAU","currency":"CNY","price":\(price),"exchangeRate":\(rate),"updatedAt":"\(timestamp)"}
        """
        return try JSONDecoder().decode(GoldQuote.self, from: Data(json.utf8))
    }
}
