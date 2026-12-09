import Foundation
import GoldMonitorCore

struct MonitorStore {
    enum Failure: LocalizedError {
        case unreadable
        case unwritable

        var errorDescription: String? {
            switch self {
            case .unreadable: "无法读取已保存的监控。"
            case .unwritable: "无法保存监控，请检查磁盘空间与权限。"
            }
        }
    }

    private let file = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "GoldPriceMonitor", directoryHint: .isDirectory)
        .appending(path: "monitors.json", directoryHint: .notDirectory)

    func load() throws -> [MonitorRule] {
        do {
            let data = try Data(contentsOf: file)
            return try JSONDecoder().decode([MonitorRule].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func save(_ rules: [MonitorRule]) throws {
        let data = try JSONEncoder().encode(rules)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
