import AppKit
import GoldMonitorCore
import OSLog

enum QuoteStatus: Equatable {
    case loading
    case live
    case unavailable
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var quote: GoldQuote?
    @Published private(set) var status: QuoteStatus = .loading
    @Published private(set) var rules: [MonitorRule] = []
    @Published private(set) var notificationsDisabled = false
    @Published private(set) var storageIssue: String?

    private let client = GoldAPIClient()
    private let store = MonitorStore()
    private let notifications = MonitorNotifications()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "GoldPriceMonitor", category: "Monitor")
    private var canWriteRules = true
    private var streamingTask: Task<Void, Never>?
    private var quoteExpiryTask: Task<Void, Never>?
    private var reminderTask: Task<Void, Never>?
    private var streamingSession: UUID?
    private var monitoringActivity: NSObjectProtocol?
    private var rulesAwaitingNotificationAccess: Set<UUID> = []

    init() {
        do {
            rules = try store.load()
        } catch {
            canWriteRules = false
            storageIssue = "无法读取已保存的监控。"
            logger.error("Loading monitors failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func startStreaming() {
        guard streamingTask == nil else { return }
        let session = UUID()
        streamingSession = session
        updateMonitoringActivity()

        streamingTask = Task { [weak self, client] in
            var retryDelay = 1
            while !Task.isCancelled {
                do {
                    for try await quote in client.quotes() {
                        guard let self, !Task.isCancelled, streamingSession == session else { return }
                        retryDelay = 1
                        receive(quote, session: session)
                    }
                } catch {
                    guard let self, !Task.isCancelled, streamingSession == session else { return }
                    logger.debug("Quote stream closed: \(error.localizedDescription, privacy: .private)")
                }

                guard !Task.isCancelled, self?.streamingSession == session else { return }
                self?.markQuoteUnavailable()
                do {
                    try await Task.sleep(for: .seconds(retryDelay))
                } catch {
                    return
                }
                retryDelay = min(retryDelay * 2, 30)
            }
        }
    }

    func stopStreaming() {
        streamingSession = nil
        streamingTask?.cancel()
        streamingTask = nil
        cancelQuoteTimers()
        status = quote == nil ? .loading : .unavailable
        updateMonitoringActivity()
    }

    func setUpNotifications() {
        notifications.setUp()
        Task { await updateNotificationSettings() }
    }

    func updateNotificationSettings() async {
        notificationsDisabled = await notifications.alertsDisabled()
    }

    func openNotificationSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        if let url {
            NSWorkspace.shared.open(url)
        }
    }

    func addRule(unit: QuoteUnit, target: Decimal, direction: ThresholdDirection) throws {
        let rule = try MonitorRule(unit: unit, target: target, direction: direction)
        try save(rules + [rule])
        rulesAwaitingNotificationAccess.insert(rule.id)
        updateMonitoringActivity()
        Task { [weak self, notifications] in
            await notifications.requestAccessIfNeeded()
            guard let self else { return }
            await updateNotificationSettings()
            guard rulesAwaitingNotificationAccess.remove(rule.id) != nil,
                  let session = streamingSession, status == .live, let quote else { return }
            evaluateRules(using: quote, now: Date(), session: session)
        }
    }

    func removeRule(_ id: UUID) throws {
        try save(rules.filter { $0.id != id })
        rulesAwaitingNotificationAccess.remove(id)
        updateMonitoringActivity()
        scheduleNextReminder()
    }

    private func receive(_ updatedQuote: GoldQuote, session: UUID) {
        guard quote.map({ updatedQuote.updatedAt >= $0.updatedAt }) ?? true else { return }
        let now = Date()
        let isFresh = updatedQuote.isFresh(at: now)
        guard updatedQuote.updatedAt <= now || isFresh else { return }
        quote = updatedQuote
        guard isFresh else {
            markQuoteUnavailable()
            return
        }

        status = .live
        scheduleQuoteExpiry(at: updatedQuote.expiryDate, session: session)
        evaluateRules(using: updatedQuote, now: now, session: session)
    }

    private func evaluateRules(using quote: GoldQuote, now: Date, session: UUID) {
        guard streamingSession == session else { return }
        var updatedRules = rules
        var alerts: [(rule: MonitorRule, kind: AlertKind)] = []
        for index in updatedRules.indices {
            guard !rulesAwaitingNotificationAccess.contains(updatedRules[index].id) else { continue }
            if let kind = updatedRules[index].observe(quote, now: now) {
                alerts.append((updatedRules[index], kind))
            }
        }

        if !alerts.isEmpty {
            do {
                try save(updatedRules)
            } catch {
                cancelReminder()
                return
            }
        }
        scheduleNextReminder()

        for alert in alerts {
            notifications.deliver(alert.kind, for: alert.rule, quote: quote) { [weak self] error in
                Task { @MainActor in
                    guard let self else { return }
                    self.logger.error("Delivering a notification failed: \(error.localizedDescription, privacy: .private)")
                    await self.updateNotificationSettings()
                }
            }
        }
    }

    private func scheduleNextReminder() {
        cancelReminder()
        guard status == .live, let session = streamingSession, let quote,
              let deadline = rules.compactMap({ rule in
                  quote.price(in: rule.unit) == nil ? nil : rule.nextReminderAt
              }).min() else { return }

        let delay = max(0, deadline.timeIntervalSinceNow)
        reminderTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }

            guard let self, !Task.isCancelled, streamingSession == session else { return }
            reminderTask = nil
            let now = Date()
            guard status == .live, let quote = self.quote, quote.isFresh(at: now) else { return }
            evaluateRules(using: quote, now: now, session: session)
        }
    }

    private func scheduleQuoteExpiry(at deadline: Date, session: UUID) {
        quoteExpiryTask?.cancel()
        let delay = max(0, deadline.timeIntervalSinceNow)
        quoteExpiryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }

            guard let self, !Task.isCancelled, streamingSession == session else { return }
            quoteExpiryTask = nil
            markQuoteUnavailable()
        }
    }

    private func cancelReminder() {
        reminderTask?.cancel()
        reminderTask = nil
    }

    private func markQuoteUnavailable() {
        status = .unavailable
        cancelQuoteTimers()
    }

    private func cancelQuoteTimers() {
        quoteExpiryTask?.cancel()
        quoteExpiryTask = nil
        cancelReminder()
    }

    private func save(_ updatedRules: [MonitorRule]) throws {
        guard canWriteRules else { throw MonitorStore.Failure.unreadable }
        do {
            try store.save(updatedRules)
            rules = updatedRules
            storageIssue = nil
        } catch {
            let failure = MonitorStore.Failure.unwritable
            storageIssue = failure.errorDescription
            logger.error("Saving monitors failed: \(error.localizedDescription, privacy: .private)")
            throw failure
        }
    }

    private func updateMonitoringActivity() {
        let hasActiveRules = streamingSession != nil && !rules.isEmpty
        if hasActiveRules, monitoringActivity == nil {
            monitoringActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "检查已启用的黄金价格监控"
            )
        } else if !hasActiveRules, let monitoringActivity {
            ProcessInfo.processInfo.endActivity(monitoringActivity)
            self.monitoringActivity = nil
        }
    }
}
