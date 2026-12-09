import Foundation
@testable import GoldMonitorCore
import XCTest

final class TradingViewQuoteTests: XCTestCase {
    private let receipt = Date(timeIntervalSince1970: 1_800_000_001)

    func testFrameUsesUTF16LengthsAndReadsCoalescedMessages() throws {
        let priceLabel = "金🪙"
        let heartbeat = "~h~1"
        let frame = "~m~3~m~金🪙~m~4~m~~h~1"

        XCTAssertEqual(TradingViewFrame.wrap(priceLabel) + TradingViewFrame.wrap(heartbeat), frame)
        XCTAssertEqual(try TradingViewFrame.payloads(in: frame), [priceLabel, heartbeat])
        XCTAssertThrowsError(try TradingViewFrame.payloads(in: "~m~4~m~金🪙"))
    }

    func testSparseGoldUpdatesKeepTimeAndIgnoreOlderQuotes() throws {
        var feed = TradingViewQuoteFeed()
        let firstPrice = try update(#"{"lp":3773.710}"#)
        XCTAssertNil(feed.apply(firstPrice, receivedAt: receipt))

        let firstTime = try update(#"{"lp_time":1800000000}"#)
        let first = try XCTUnwrap(feed.apply(firstTime, receivedAt: receipt))
        XCTAssertEqual(first.price(in: .usd), Decimal(string: "3773.710"))
        XCTAssertEqual(first.updatedAt, Date(timeIntervalSince1970: 1_800_000_000))

        let nextPrice = try update(#"{"lp":3773.599000000001}"#)
        let next = try XCTUnwrap(feed.apply(nextPrice, receivedAt: receipt))
        XCTAssertEqual(next.price(in: .usd), Decimal(string: "3773.599"))
        XCTAssertEqual(next.updatedAt, first.updatedAt)

        let older = try update(#"{"lp":3760,"lp_time":1799999999}"#)
        XCTAssertNil(feed.apply(older, receivedAt: receipt))

        let future = try update(#"{"lp":3800,"lp_time":1800003600}"#)
        XCTAssertNil(feed.apply(future, receivedAt: receipt))

        let nextTime = try update(#"{"lp_time":1800000001}"#)
        let latest = try XCTUnwrap(feed.apply(nextTime, receivedAt: receipt))
        XCTAssertEqual(latest.price(in: .usd), next.price(in: .usd))
        XCTAssertEqual(latest.updatedAt, first.updatedAt.addingTimeInterval(1))
    }

    func testRateAddsCNYWithoutChangingGoldPriceOrTimestamp() throws {
        var feed = TradingViewQuoteFeed()
        let gold = try update(#"{"lp":4000,"lp_time":1800000000}"#)
        let withoutRate = try XCTUnwrap(feed.apply(gold, receivedAt: receipt))
        XCTAssertNil(withoutRate.price(in: .cny))
        XCTAssertNil(withoutRate.exchangeRate)

        let rate = try update(#"{"lp":7}"#, for: TradingViewQuoteFeed.rateSymbol)
        XCTAssertNil(feed.apply(rate, receivedAt: receipt))
        let rateTime = try update(#"{"lp_time":1799997600}"#, for: TradingViewQuoteFeed.rateSymbol)
        let withRate = try XCTUnwrap(feed.apply(rateTime, receivedAt: receipt))
        XCTAssertEqual(withRate.exchangeRate, 7)
        XCTAssertEqual(withRate.price(in: .usd), 4_000)
        XCTAssertEqual(withRate.updatedAt, withoutRate.updatedAt)
        let cny = try XCTUnwrap(withRate.price(in: .cny))
        XCTAssertEqual(NSDecimalNumber(decimal: cny).doubleValue, 28_000 / 31.1034768, accuracy: 1e-9)
    }

    private func update(_ fields: String, for symbol: String = TradingViewQuoteFeed.goldSymbol) throws -> TradingViewMessage.Quote {
        let json = #"{"m":"qsd","p":["qs_sample",{"n":"\#(symbol)","s":"ok","v":\#(fields)}]}"#
        let message = try JSONDecoder().decode(TradingViewMessage.self, from: Data(json.utf8))
        return try XCTUnwrap(message.update?.quote)
    }
}
