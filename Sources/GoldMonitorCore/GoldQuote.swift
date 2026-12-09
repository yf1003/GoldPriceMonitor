import Foundation

public enum QuoteUnit: String, CaseIterable, Codable, Identifiable, Sendable {
    case usd
    case cny

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .usd: "美元"
        case .cny: "人民币"
        }
    }

    public var symbol: String {
        switch self {
        case .usd: "$"
        case .cny: "¥"
        }
    }

    public var unitLabel: String {
        switch self {
        case .usd: "美元/金衡盎司"
        case .cny: "人民币/克"
        }
    }

    public var displayFractionDigits: Int {
        switch self {
        case .usd: 3
        case .cny: 2
        }
    }
}

public struct GoldQuote: Decodable, Equatable, Sendable {
    private static let gramsPerTroyOunce = Decimal(sign: .plus, exponent: -7, significand: 311_034_768)
    private static let maximumAge: TimeInterval = 120
    static let clockSkewAllowance: TimeInterval = 5

    public let updatedAt: Date
    public let exchangeRate: Decimal?
    private let usdPerTroyOunce: Decimal
    private let cnyPerGram: Decimal?

    public var expiryDate: Date { updatedAt.addingTimeInterval(Self.maximumAge) }

    private enum CodingKeys: String, CodingKey {
        case currency, symbol, price, exchangeRate, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let currency = try values.decode(String.self, forKey: .currency)
        let symbol = try values.decode(String.self, forKey: .symbol)
        guard currency == "CNY", symbol == "XAU" else {
            throw DecodingError.dataCorruptedError(
                forKey: .currency, in: values, debugDescription: "Expected a gold quote in CNY."
            )
        }

        let cnyPerTroyOunce = try values.decode(Decimal.self, forKey: .price)
        let exchangeRate = try values.decode(Decimal.self, forKey: .exchangeRate)
        guard let usdPerTroyOunce = Self.positiveQuotient(cnyPerTroyOunce, exchangeRate),
              let cnyPerGram = Self.positiveQuotient(cnyPerTroyOunce, Self.gramsPerTroyOunce) else {
            throw DecodingError.dataCorruptedError(
                forKey: .price, in: values, debugDescription: "Expected a positive price and exchange rate."
            )
        }

        let timestamp = try values.decode(String.self, forKey: .updatedAt)
        let fractionalFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractionalFormat.parse(timestamp))
                ?? (try? Date.ISO8601FormatStyle().parse(timestamp)) else {
            throw DecodingError.dataCorruptedError(
                forKey: .updatedAt, in: values, debugDescription: "Expected an ISO 8601 quote timestamp."
            )
        }

        self.updatedAt = date
        self.exchangeRate = exchangeRate
        self.usdPerTroyOunce = usdPerTroyOunce
        self.cnyPerGram = cnyPerGram
    }

    init(usdPerTroyOunce: Decimal, exchangeRate: Decimal?, updatedAt: Date) {
        self.updatedAt = updatedAt
        self.exchangeRate = exchangeRate
        self.usdPerTroyOunce = usdPerTroyOunce

        if var exchangeRate {
            var goldPrice = usdPerTroyOunce
            var cnyPerTroyOunce = Decimal()
            let calculation = NSDecimalMultiply(&cnyPerTroyOunce, &goldPrice, &exchangeRate, .plain)
            if calculation == .noError || calculation == .lossOfPrecision {
                cnyPerGram = Self.positiveQuotient(cnyPerTroyOunce, Self.gramsPerTroyOunce)
            } else {
                cnyPerGram = nil
            }
        } else {
            cnyPerGram = nil
        }
    }

    public func price(in unit: QuoteUnit) -> Decimal? {
        switch unit {
        case .usd: usdPerTroyOunce
        case .cny: cnyPerGram
        }
    }

    public func isFresh(at date: Date) -> Bool {
        date >= updatedAt.addingTimeInterval(-Self.clockSkewAllowance) && date <= expiryDate
    }

    private static func positiveQuotient(_ dividend: Decimal, _ divisor: Decimal) -> Decimal? {
        guard dividend.isFinite, divisor.isFinite, dividend > 0, divisor > 0 else { return nil }

        var dividend = dividend
        var divisor = divisor
        var result = Decimal()
        let calculation = NSDecimalDivide(&result, &dividend, &divisor, .plain)
        guard calculation == .noError || calculation == .lossOfPrecision,
              result.isFinite, result > 0 else { return nil }
        return result
    }
}
