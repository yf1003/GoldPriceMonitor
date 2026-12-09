import AppKit
import GoldMonitorCore
import SwiftUI

@MainActor
struct MonitorWindow: View {
    @ObservedObject var model: MonitorModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var isAddingRule = false
    @State private var removalError: String?

    private var gold: Color {
        colorScheme == .dark
            ? Color(red: 0.95, green: 0.78, blue: 0.42)
            : Color(red: 0.47, green: 0.31, blue: 0.08)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            heading
            HStack(spacing: 10) {
                QuoteCard(
                    title: "XAUUSD 最新价",
                    unit: .usd,
                    value: model.quote?.price(in: .usd)
                )
                QuoteCard(
                    title: "人民币参考价",
                    unit: .cny,
                    value: model.quote?.price(in: .cny)
                )
            }
            if model.notificationsDisabled {
                notificationSettings
            }
            if let storageIssue = model.storageIssue {
                Label(storageIssue, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            monitors
        }
        .padding(22)
        .frame(minWidth: 430, minHeight: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $isAddingRule) {
            AddMonitorSheet(model: model)
        }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(gold)
                .frame(width: 40, height: 40)
                .background(gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("黄金行情")
                    .font(.system(size: 21, weight: .semibold))
                if let quote = model.quote {
                    Text("报价时间 \(quote.updatedAt, format: .dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second())")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)
            quoteStatus
        }
    }

    private var quoteStatus: some View {
        let label: String
        let indicator: Color
        switch model.status {
        case .loading:
            label = "正在取价"
            indicator = .secondary
        case .live:
            label = "行情已更新"
            indicator = .green
        case .unavailable:
            label = model.quote == nil ? "行情暂不可用" : "显示上次行情"
            indicator = gold
        }

        return HStack(spacing: 6) {
            Circle()
                .fill(indicator)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(label)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.06), in: Capsule())
        .fixedSize()
    }

    private var notificationSettings: some View {
        HStack(spacing: 8) {
            Label("系统通知已关闭", systemImage: "bell.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("打开系统设置") { model.openNotificationSettings() }
                .controlSize(.small)
        }
        .padding(10)
        .background(gold.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var monitors: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("价格监控")
                    .font(.headline)
                Spacer()
                Button {
                    removalError = nil
                    isAddingRule = true
                } label: {
                    Label("添加监控", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            if let removalError {
                Label(removalError, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if model.rules.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "bell")
                        .font(.system(size: 22))
                        .accessibilityHidden(true)
                    Text("暂无监控")
                        .font(.callout)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 114)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.rules) { rule in
                            if rule.id != model.rules.first?.id {
                                Divider().padding(.horizontal, 12)
                            }
                            MonitorRuleRow(
                                rule: rule,
                                hasLivePrice: model.status == .live && model.quote?.price(in: rule.unit) != nil,
                                gold: gold,
                                remove: { removeRule(rule.id) }
                            )
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func removeRule(_ id: UUID) {
        do {
            try model.removeRule(id)
            removalError = nil
        } catch {
            removalError = error.localizedDescription
        }
    }
}

private struct QuoteCard: View {
    let title: String
    let unit: QuoteUnit
    let value: Decimal?

    private var formattedPrice: String? {
        value?.formatted(.number.precision(.fractionLength(unit.displayFractionDigits)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text(formattedPrice ?? "—")
                .font(.system(size: 27, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityLabel(formattedPrice ?? "暂无报价")
            Text(unit.unitLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MonitorRuleRow: View {
    let rule: MonitorRule
    let hasLivePrice: Bool
    let gold: Color
    let remove: () -> Void

    private let numbers = Decimal.FormatStyle.number.precision(.fractionLength(0...12))

    private var ruleTitle: String {
        let target = "\(rule.target.formatted(numbers)) \(rule.unit.unitLabel)"
        if let direction = rule.direction {
            return "\(direction.displayName) \(target)"
        }
        return target
    }

    private var ruleStatus: (label: String, isActive: Bool) {
        guard hasLivePrice else { return ("等待报价", false) }
        if rule.direction != nil {
            return rule.isInside ? ("已触发", true) : ("等待触发", false)
        }
        return rule.isInside ? ("区间内", true) : ("区间外", false)
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ruleTitle)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                if let range = rule.range {
                    Text("\(range.lowerBound.formatted(numbers))～\(range.upperBound.formatted(numbers))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(ruleStatus.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(ruleStatus.isActive ? gold : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ruleStatus.isActive ? gold.opacity(0.12) : .primary.opacity(0.055), in: Capsule())

            Button(role: .destructive, action: remove) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("移除监控")
            .accessibilityLabel("移除\(ruleTitle)的监控")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

@MainActor
private struct AddMonitorSheet: View {
    @ObservedObject var model: MonitorModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTargetFocused: Bool
    @State private var unit: QuoteUnit = .cny
    @State private var direction: ThresholdDirection = .above
    @State private var target = ""
    @State private var formError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加价格监控")
                .font(.title2.weight(.semibold))

            Picker("单位", selection: $unit) {
                ForEach(QuoteUnit.allCases, id: \.self) { unit in
                    Text(unit.displayName).tag(unit)
                }
            }
            .pickerStyle(.segmented)

            Picker("触发条件", selection: $direction) {
                ForEach(ThresholdDirection.allCases) { direction in
                    Text(direction.displayName).tag(direction)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 5) {
                Text("目标价")
                    .font(.callout.weight(.medium))
                TextField("目标价", text: $target, prompt: Text(unit.unitLabel))
                    .labelsHidden()
                    .focused($isTargetFocused)
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)

            if let formError {
                Label(formError, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("添加", action: save)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 386)
        .onAppear { isTargetFocused = true }
        .onChange(of: target) { _ in formError = nil }
        .onChange(of: direction) { _ in formError = nil }
        .onChange(of: unit) { _ in formError = nil }
    }

    private func save() {
        guard let targetPrice = parseDecimal(target), targetPrice.isFinite, targetPrice > 0 else {
            formError = "请输入大于零的目标价。"
            isTargetFocused = true
            return
        }

        do {
            try model.addRule(unit: unit, target: targetPrice, direction: direction)
            dismiss()
        } catch {
            formError = error.localizedDescription
        }
    }

    private func parseDecimal(_ text: String) -> Decimal? {
        var normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
        if let localSeparator = Locale.current.decimalSeparator, localSeparator != "." {
            normalized = normalized.replacingOccurrences(of: localSeparator, with: ".")
        }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        let digits = parts.joined()
        guard parts.count <= 2, !digits.isEmpty, digits.allSatisfy({ "0123456789".contains($0) }) else {
            return nil
        }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }
}
