import Foundation

public enum AlertKind: Equatable, Sendable {
    case entered
    case left
    case reminder
}

public enum ThresholdDirection: String, CaseIterable, Codable, Identifiable, Sendable {
    case above
    case below

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .above: "高于"
        case .below: "低于"
        }
    }
}

public struct MonitorRule: Codable, Identifiable, Sendable {
    private static let reminderInterval: TimeInterval = 5 * 60

    public let id: UUID
    public let unit: QuoteUnit
    public let target: Decimal
    public let direction: ThresholdDirection?
    public let difference: Decimal
    public let lowerBound: Decimal
    public let upperBound: Decimal
    public private(set) var isInside: Bool
    public private(set) var nextReminderAt: Date?

    public var range: ClosedRange<Decimal>? {
        direction == nil ? lowerBound...upperBound : nil
    }

    public enum ValidationError: LocalizedError, Equatable, Sendable {
        case invalidTarget
        case invalidRange
        case quoteUnavailable
        case staleQuote
        case alreadyInside

        public var errorDescription: String? {
            switch self {
            case .invalidTarget: "请输入大于零的有效目标价。"
            case .invalidRange: "请输入有效价位和通知差值。价位须大于零，通知差值须大于或等于零。"
            case .quoteUnavailable: "行情暂不可用，请等到收到报价后添加监控。"
            case .staleQuote: "行情已过期，请等到报价更新后添加监控。"
            case .alreadyInside: "当前价格已在此区间内，请等到价格离开区间后添加。"
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, unit, target, direction, difference, isInside, nextReminderAt
    }

    public init(unit: QuoteUnit, target: Decimal, direction: ThresholdDirection) throws {
        try Self.validateThreshold(target)
        self.id = UUID()
        self.unit = unit
        self.target = target
        self.direction = direction
        self.difference = 0
        self.lowerBound = target
        self.upperBound = target
        self.isInside = false
        self.nextReminderAt = nil
    }

    public init(unit: QuoteUnit, target: Decimal, difference: Decimal, quote: GoldQuote?, now: Date) throws {
        let (lowerBound, upperBound) = try Self.bounds(target: target, difference: difference)
        guard let quote else { throw ValidationError.quoteUnavailable }
        guard quote.isFresh(at: now) else { throw ValidationError.staleQuote }
        guard let price = quote.price(in: unit) else { throw ValidationError.quoteUnavailable }
        guard !(lowerBound...upperBound).contains(price) else {
            throw ValidationError.alreadyInside
        }

        self.id = UUID()
        self.unit = unit
        self.target = target
        self.direction = nil
        self.difference = difference
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.isInside = false
        self.nextReminderAt = nil
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try values.decode(UUID.self, forKey: .id)
        self.unit = try values.decode(QuoteUnit.self, forKey: .unit)
        self.target = try values.decode(Decimal.self, forKey: .target)
        self.direction = try values.decodeIfPresent(ThresholdDirection.self, forKey: .direction)
        self.isInside = try values.decode(Bool.self, forKey: .isInside)
        self.nextReminderAt = try values.decodeIfPresent(Date.self, forKey: .nextReminderAt)

        if direction == nil {
            self.difference = try values.decode(Decimal.self, forKey: .difference)
            (self.lowerBound, self.upperBound) = try Self.bounds(target: target, difference: difference)
        } else {
            try Self.validateThreshold(target)
            self.difference = 0
            self.lowerBound = target
            self.upperBound = target
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(unit, forKey: .unit)
        try values.encode(target, forKey: .target)
        if let direction {
            try values.encode(direction, forKey: .direction)
        } else {
            try values.encode(difference, forKey: .difference)
        }
        try values.encode(isInside, forKey: .isInside)
        try values.encodeIfPresent(nextReminderAt, forKey: .nextReminderAt)
    }

    public mutating func observe(_ quote: GoldQuote, now: Date) -> AlertKind? {
        guard quote.isFresh(at: now), let price = quote.price(in: unit) else { return nil }

        let satisfiesCondition = switch direction {
        case .above: price > target
        case .below: price < target
        case nil: (lowerBound...upperBound).contains(price)
        }
        if satisfiesCondition != isInside {
            isInside = satisfiesCondition
            nextReminderAt = isInside ? now.addingTimeInterval(Self.reminderInterval) : nil
            return isInside ? .entered : .left
        }

        if isInside, let nextReminderAt, now >= nextReminderAt {
            self.nextReminderAt = now.addingTimeInterval(Self.reminderInterval)
            return .reminder
        }
        return nil
    }

    private static func validateThreshold(_ target: Decimal) throws {
        guard target.isFinite, target > 0 else { throw ValidationError.invalidTarget }
    }

    private static func bounds(target: Decimal, difference: Decimal) throws -> (Decimal, Decimal) {
        guard target.isFinite, difference.isFinite, target > 0, difference >= 0 else {
            throw ValidationError.invalidRange
        }

        var target = target
        var difference = difference
        var lowerBound = Decimal()
        var upperBound = Decimal()
        guard NSDecimalSubtract(&lowerBound, &target, &difference, .plain) == .noError,
              NSDecimalAdd(&upperBound, &target, &difference, .plain) == .noError else {
            throw ValidationError.invalidRange
        }
        return (lowerBound, upperBound)
    }
}
