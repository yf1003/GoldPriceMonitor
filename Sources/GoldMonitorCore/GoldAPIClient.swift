import Foundation

public struct GoldAPIClient: Sendable {
    private static let endpoint = URL(string: "wss://data.tradingview.com/socket.io/websocket?from=symbols%2FXAUUSD%2F&auth=sessionid")!
    private static let receiveTimeout = DispatchTimeInterval.seconds(45)
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        self.session = URLSession(configuration: configuration)
    }

    public func quotes() -> AsyncThrowingStream<GoldQuote, Error> {
        var request = URLRequest(url: Self.endpoint)
        request.setValue("https://www.tradingview.com", forHTTPHeaderField: "Origin")
        let socket = session.webSocketTask(with: request)

        return AsyncThrowingStream { continuation in
            let worker = Task {
                let receiveTimer = DispatchSource.makeTimerSource()
                receiveTimer.setEventHandler { continuation.finish(throwing: URLError(.timedOut)) }
                receiveTimer.schedule(deadline: .now() + Self.receiveTimeout)
                receiveTimer.activate()
                defer {
                    receiveTimer.cancel()
                    socket.cancel(with: .goingAway, reason: nil)
                }

                socket.resume()
                do {
                    try await Self.consume(socket, receiveTimer: receiveTimer, yield: { continuation.yield($0) })
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
                socket.cancel(with: .goingAway, reason: nil)
            }
        }
    }

    private static func consume(
        _ socket: URLSessionWebSocketTask,
        receiveTimer: DispatchSourceTimer,
        yield: (GoldQuote) -> Void
    ) async throws {
        let quoteSession = "qs_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        let decoder = JSONDecoder()
        var feed = TradingViewQuoteFeed()
        var subscribed = false

        while !Task.isCancelled {
            let frame = try await socket.receive()
            receiveTimer.schedule(deadline: .now() + receiveTimeout)
            guard case let .string(text) = frame else { throw TradingViewError.invalidMessage }

            for payload in try TradingViewFrame.payloads(in: text) {
                if payload.hasPrefix("~h~") {
                    try await socket.send(.string(TradingViewFrame.wrap(payload)))
                    continue
                }

                let message = try decoder.decode(TradingViewMessage.self, from: Data(payload.utf8))
                if !subscribed {
                    guard message.sessionID != nil else { throw TradingViewError.invalidMessage }
                    try await subscribe(socket, quoteSession: quoteSession)
                    subscribed = true
                    continue
                }

                if message.method == "critical_error" || message.method == "protocol_error" {
                    throw TradingViewError.subscriptionFailed
                }
                guard let update = message.update, update.session == quoteSession else { continue }
                if update.quote.symbol == TradingViewQuoteFeed.goldSymbol, update.quote.status != "ok" {
                    throw TradingViewError.subscriptionFailed
                }
                if let quote = feed.apply(update.quote) { yield(quote) }
            }
        }
    }

    private static func subscribe(_ socket: URLSessionWebSocketTask, quoteSession: String) async throws {
        let encoder = JSONEncoder()
        let symbols = [TradingViewQuoteFeed.goldSymbol, TradingViewQuoteFeed.rateSymbol]
        let commands = [
            TradingViewCommand(m: "set_auth_token", p: ["unauthorized_user_token"]),
            TradingViewCommand(m: "quote_create_session", p: [quoteSession]),
            TradingViewCommand(m: "quote_set_fields", p: [quoteSession, "lp", "lp_time"]),
            TradingViewCommand(m: "quote_add_symbols", p: [quoteSession] + symbols),
            TradingViewCommand(m: "quote_fast_symbols", p: [quoteSession] + symbols),
        ]
        for command in commands {
            let payload = String(decoding: try encoder.encode(command), as: UTF8.self)
            try await socket.send(.string(TradingViewFrame.wrap(payload)))
        }
    }
}

private enum TradingViewError: LocalizedError {
    case invalidMessage
    case subscriptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidMessage: "TradingView 返回了无法识别的行情消息。"
        case .subscriptionFailed: "TradingView 未能订阅 XAUUSD 行情。"
        }
    }
}

private struct TradingViewCommand: Encodable {
    let m: String
    let p: [String]
}

enum TradingViewFrame {
    private static let marker = Array("~m~".utf16)

    static func wrap(_ payload: String) -> String {
        "~m~\(payload.utf16.count)~m~\(payload)"
    }

    static func payloads(in text: String) throws -> [String] {
        // TradingView counts UTF-16 code units, as JavaScript does with string.length.
        let characters = Array(text.utf16)
        var payloads: [String] = []
        var index = characters.startIndex
        while index < characters.endIndex {
            guard characters[index...].starts(with: marker) else { throw TradingViewError.invalidMessage }
            let lengthStart = index + marker.count
            guard let lengthEnd = characters[lengthStart...].firstIndex(of: marker[0]),
                  characters[lengthEnd...].starts(with: marker),
                  let length = Int(String(decoding: characters[lengthStart..<lengthEnd], as: UTF16.self)),
                  length >= 0 else { throw TradingViewError.invalidMessage }
            let start = lengthEnd + marker.count
            guard length <= characters.endIndex - start else { throw TradingViewError.invalidMessage }
            index = start + length
            payloads.append(String(decoding: characters[start..<index], as: UTF16.self))
        }
        return payloads
    }
}

struct TradingViewMessage: Decodable {
    struct Quote: Decodable {
        struct Fields: Decodable {
            let price: Decimal?
            let timestamp: TimeInterval?

            private enum CodingKeys: String, CodingKey {
                case price = "lp"
                case timestamp = "lp_time"
            }
        }

        let symbol: String
        let status: String
        let fields: Fields?

        private enum CodingKeys: String, CodingKey {
            case symbol = "n"
            case status = "s"
            case fields = "v"
        }
    }

    let sessionID: String?
    let method: String?
    let update: (session: String, quote: Quote)?

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case method = "m"
        case parameters = "p"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try values.decodeIfPresent(String.self, forKey: .sessionID)
        method = try values.decodeIfPresent(String.self, forKey: .method)
        if method == "qsd" || method == "quote_symbol_data" {
            var parameters = try values.nestedUnkeyedContainer(forKey: .parameters)
            update = (try parameters.decode(String.self), try parameters.decode(Quote.self))
        } else {
            update = nil
        }
    }
}

struct TradingViewQuoteFeed {
    static let goldSymbol = "FX_IDC:XAUUSD"
    static let rateSymbol = "FX_IDC:USDCNY"

    private struct LastPrice {
        var price: Decimal?
        var timestamp: TimeInterval?

        mutating func apply(_ fields: TradingViewMessage.Quote.Fields, receivedAt: Date) {
            if let price = fields.price, !price.isFinite || price <= 0 { return }
            if let timestamp = fields.timestamp {
                let latestAllowed = receivedAt.timeIntervalSince1970 + GoldQuote.clockSkewAllowance
                guard timestamp > 0, timestamp <= latestAllowed,
                      self.timestamp.map({ timestamp >= $0 }) ?? true else { return }
                self.timestamp = timestamp
            }
            if let price = fields.price {
                self.price = price
            }
        }
    }

    private var gold = LastPrice()
    private var rate = LastPrice()
    private var latestQuote: GoldQuote?

    mutating func apply(_ update: TradingViewMessage.Quote, receivedAt: Date = .now) -> GoldQuote? {
        switch update.symbol {
        case Self.goldSymbol:
            guard update.status == "ok", let fields = update.fields else { return nil }
            gold.apply(fields, receivedAt: receivedAt)
        case Self.rateSymbol:
            if update.status != "ok" {
                rate = LastPrice()
            } else if let fields = update.fields {
                rate.apply(fields, receivedAt: receivedAt)
            }
        default:
            return nil
        }

        guard var wirePrice = gold.price, let timestamp = gold.timestamp else { return nil }
        // Remove binary floating-point noise from the wire price at the feed's tick precision.
        var price = Decimal()
        NSDecimalRound(&price, &wirePrice, QuoteUnit.usd.displayFractionDigits, .plain)
        let quote = GoldQuote(
            usdPerTroyOunce: price,
            exchangeRate: rate.timestamp == nil ? nil : rate.price,
            updatedAt: Date(timeIntervalSince1970: timestamp)
        )
        guard latestQuote != quote else { return nil }
        latestQuote = quote
        return quote
    }
}
