import Foundation
@testable import GoldMonitorCore
import XCTest

final class ThresholdRuleTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 10_000)
    private let gramsPerTroyOunce = Decimal(sign: .plus, exponent: -7, significand: 311_034_768)

    func testAboveAlertsOnFirstMatchingQuoteAndReentersAfterEquality() throws {
        var rule = try MonitorRule(unit: .usd, target: 3_700, direction: .above)
        XCTAssertFalse(rule.isInside)
        XCTAssertNil(rule.nextReminderAt)

        XCTAssertEqual(rule.observe(quote(usd: 3_701), now: start), .entered)
        XCTAssertEqual(rule.nextReminderAt, time(300))
        XCTAssertNil(rule.observe(quote(usd: 3_702, after: 299), now: time(299)))
        XCTAssertEqual(rule.observe(quote(usd: 3_702, after: 300), now: time(300)), .reminder)
        XCTAssertEqual(rule.nextReminderAt, time(600))
        XCTAssertNil(rule.observe(quote(usd: 3_702, after: 300), now: time(300)))

        XCTAssertEqual(rule.observe(quote(usd: 3_700, after: 301), now: time(301)), .left)
        XCTAssertFalse(rule.isInside)
        XCTAssertNil(rule.nextReminderAt)
        XCTAssertNil(rule.observe(quote(usd: 3_700, after: 302), now: time(302)))
        XCTAssertEqual(rule.observe(quote(usd: 3_701, after: 303), now: time(303)), .entered)
        XCTAssertEqual(rule.nextReminderAt, time(603))
    }

    func testBelowUsesSelectedUnitAndRequiresStrictlyLowerPrice() throws {
        var rule = try MonitorRule(unit: .cny, target: 10, direction: .below)

        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce, rate: 11), now: start))
        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce, rate: 10, after: 1), now: time(1)))
        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 9, after: 2), now: time(2)), .entered)
        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 10, after: 3), now: time(3)), .left)
        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce, rate: 10, after: 4), now: time(4)))
        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 9, after: 5), now: time(5)), .entered)
    }

    func testMissingUnitAndStaleQuotePreserveActiveStateAndReminder() throws {
        var rule = try MonitorRule(unit: .cny, target: 10, direction: .above)
        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce), now: start))
        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 11, after: 1), now: time(1)), .entered)

        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce, after: 301), now: time(301)))
        XCTAssertNil(rule.observe(quote(usd: gramsPerTroyOunce, rate: 9, after: 2), now: time(301)))
        XCTAssertTrue(rule.isInside)
        XCTAssertEqual(rule.nextReminderAt, time(301))

        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 11, after: 302), now: time(302)), .reminder)
        XCTAssertEqual(rule.nextReminderAt, time(602))
    }

    func testThresholdRequiresPositiveFiniteTarget() {
        for target in [Decimal.zero, -1, Decimal.nan] {
            XCTAssertThrowsError(try MonitorRule(unit: .usd, target: target, direction: .above)) {
                XCTAssertEqual($0 as? MonitorRule.ValidationError, .invalidTarget)
            }
        }
    }

    func testActiveThresholdSurvivesRoundTripWithItsReminder() throws {
        var rule = try MonitorRule(unit: .usd, target: 3_700, direction: .below)
        XCTAssertEqual(rule.observe(quote(usd: 3_699), now: start), .entered)

        let data = try JSONEncoder().encode(rule)
        var restored = try JSONDecoder().decode(MonitorRule.self, from: data)
        XCTAssertEqual(restored.id, rule.id)
        XCTAssertEqual(restored.unit, .usd)
        XCTAssertEqual(restored.target, 3_700)
        XCTAssertEqual(restored.direction, .below)
        XCTAssertNil(restored.range)
        XCTAssertTrue(restored.isInside)
        XCTAssertEqual(restored.nextReminderAt, time(300))
        XCTAssertNil(restored.observe(quote(usd: 3_699, after: 299), now: time(299)))
        XCTAssertEqual(restored.observe(quote(usd: 3_699, after: 300), now: time(300)), .reminder)
    }

    func testLegacySavedIntervalWithoutDirectionRetainsBoundsAndReminder() throws {
        let json = """
        [{"id":"938BC474-8383-4618-8BDF-47ADE50B256C","unit":"cny","target":800,
          "difference":30,"isInside":true,"nextReminderAt":10300}]
        """
        let rules = try JSONDecoder().decode([MonitorRule].self, from: Data(json.utf8))
        var rule = try XCTUnwrap(rules.first)

        XCTAssertEqual(rule.id, UUID(uuidString: "938BC474-8383-4618-8BDF-47ADE50B256C"))
        XCTAssertEqual(rule.unit, .cny)
        XCTAssertEqual(rule.target, 800)
        XCTAssertNil(rule.direction)
        XCTAssertEqual(rule.difference, 30)
        XCTAssertEqual(rule.range, 770...830)
        XCTAssertTrue(rule.isInside)
        XCTAssertEqual(rule.nextReminderAt, time(300))
        XCTAssertEqual(rule.observe(quote(usd: gramsPerTroyOunce, rate: 830, after: 300), now: time(300)), .reminder)
    }

    private func time(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    private func quote(usd: Decimal, rate: Decimal? = nil, after seconds: TimeInterval = 0) -> GoldQuote {
        GoldQuote(usdPerTroyOunce: usd, exchangeRate: rate, updatedAt: time(seconds))
    }
}
