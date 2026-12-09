import AppKit
import SwiftUI

private enum MonitorWindowKey: String, Codable {
    case main

    static let sceneID = "gold-monitor"
}

@main
struct GoldPriceMonitorApp: App {
    @NSApplicationDelegateAdaptor(MonitorAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("黄金价格监控", id: MonitorWindowKey.sceneID, for: MonitorWindowKey.self) { _ in
            MonitorWindow(model: delegate.model)
        } defaultValue: {
            .main
        }
        .defaultSize(width: 460, height: 500)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }

        MenuBarExtra("黄金价格监控", systemImage: "chart.line.uptrend.xyaxis") {
            MonitorMenu()
        }
    }
}

private struct MonitorMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("显示窗口") {
            openWindow(id: MonitorWindowKey.sceneID, value: MonitorWindowKey.main)
            if #available(macOS 14, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }

        Divider()

        Button("退出黄金价格监控") {
            NSApp.terminate(nil)
        }
    }
}

@MainActor
final class MonitorAppDelegate: NSObject, NSApplicationDelegate {
    let model = MonitorModel()
    private var powerObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.setUpNotifications()
        model.startStreaming()
        let center = NSWorkspace.shared.notificationCenter
        powerObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.model.stopStreaming() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.model.stopStreaming()
                    self?.model.startStreaming()
                }
            }
        ]
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await model.updateNotificationSettings() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopStreaming()
        for observer in powerObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }
}
