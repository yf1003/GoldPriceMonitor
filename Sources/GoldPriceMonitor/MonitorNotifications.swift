import Foundation
import GoldMonitorCore
import UserNotifications

@MainActor
final class MonitorNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var accessRequest: Task<Void, Never>?

    func setUp() {
        center.delegate = self
    }

    func alertsDisabled() async -> Bool {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus != .notDetermined else { return false }
        return settings.authorizationStatus == .denied || settings.alertSetting == .disabled
    }

    func requestAccessIfNeeded() async {
        if let accessRequest {
            await accessRequest.value
            return
        }
        let request = Task { [center] in
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: .alert)
        }
        accessRequest = request
        await request.value
        accessRequest = nil
    }

    func deliver(
        _ kind: AlertKind,
        for rule: MonitorRule,
        quote: GoldQuote,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        guard let quotePrice = quote.price(in: rule.unit) else { return }
        let price = quotePrice.formatted(.number.precision(.fractionLength(rule.unit.displayFractionDigits)))
        let content = UNMutableNotificationContent()
        content.title = title(for: kind, rule: rule)
        content.body = "当前报价 \(price) \(rule.unit.unitLabel)"

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { onError(error) }
        }
    }

    private func title(for kind: AlertKind, rule: MonitorRule) -> String {
        let target = NSDecimalNumber(decimal: rule.target).stringValue
        if let direction = rule.direction {
            let threshold = "\(target) \(rule.unit.unitLabel)"
            switch (kind, direction) {
            case (.entered, _): return "金价\(direction.displayName) \(threshold)"
            case (.left, .above): return "金价回到 \(threshold) 或以下"
            case (.left, .below): return "金价回到 \(threshold) 或以上"
            case (.reminder, _): return "金价仍\(direction.displayName) \(threshold)"
            }
        }
        switch kind {
        case .entered: return "进入\(target)区间，请留意"
        case .left: return "离开\(target)区间"
        case .reminder: return "仍在\(target)区间，请留意"
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
