import Foundation

// MARK: - Data Models

struct QuotaWindow: Codable, Equatable {
    var label: String
    var usedPercent: Double?       // 0...100
    var windowMinutes: Int?
    var resetsAt: Date?

    var remainingPercent: Double? {
        guard let used = usedPercent else { return nil }
        return max(0, min(100, 100.0 - used))
    }

    var isExpired: Bool {
        guard let r = resetsAt else { return false }
        return r <= Date()
    }
}

enum QuotaSource: String, Codable {
    case codexSessionLog = "本地会话日志"
    case agyCLI = "agy CLI"
    case manual = "手动录入"
    case unavailable = "未配置"
}

struct QuotaGroup: Equatable {
    var name: String
    var windows: [QuotaWindow]
}

struct ProviderQuota: Equatable {
    var name: String
    var subtitle: String
    var plan: String?
    var primary: QuotaWindow?
    var secondary: QuotaWindow?
    var groups: [QuotaGroup] = []
    var source: QuotaSource
    var updatedAt: Date?
    var note: String?
}

struct ManualQuotaEntry: Codable {
    var remaining5h: Double?
    var reset5h: Date?
    var remainingWeekly: Double?
    var resetWeekly: Date?
    var plan: String?
    var updatedAt: Date?
}

struct AppConfig: Codable {
    var agyBinaryPath: String?
    var antigravityManual: ManualQuotaEntry?
    var codexManual: ManualQuotaEntry?
    var refreshIntervalSeconds: Double?
}

// MARK: - Config Persistence

final class ConfigStore {
    static let shared = ConfigStore()
    let configDir: URL
    let configURL: URL

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.configDir = home.appendingPathComponent(".quota-float", isDirectory: true)
        self.configURL = configDir.appendingPathComponent("config.json")
    }

    func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL) else {
            return AppConfig()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(AppConfig.self, from: data)) ?? AppConfig()
    }

    func save(_ config: AppConfig) {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }
}

// MARK: - Time Formatting

enum TimeFormatterHelper {
    static func countdownString(to target: Date?, now: Date = Date()) -> String {
        guard let target = target else { return "--" }
        let diff = Int(target.timeIntervalSince(now))
        if diff <= 0 {
            return "已到重置时间"
        }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let minutes = (diff % 3600) / 60
        let seconds = diff % 60
        if days > 0 {
            return "\(days)天\(hours)时后"
        } else if hours > 0 {
            return "\(hours)时\(minutes)分后"
        } else if minutes > 0 {
            return "\(minutes)分\(seconds)秒后"
        } else {
            return "\(seconds)秒后"
        }
    }

    static func absoluteResetString(for target: Date?, now: Date = Date()) -> String {
        guard let target = target else { return "" }
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        if cal.isDate(target, inSameDayAs: now) {
            df.dateFormat = "HH:mm"
        } else {
            df.dateFormat = "MM/dd HH:mm"
        }
        return df.string(from: target)
    }

    static func shortTime(_ date: Date?) -> String {
        guard let date = date else { return "--:--" }
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }

    static func parseDate(_ value: Any?) -> Date? {
        if let num = value as? Double {
            if num > 1_000_000_000_000 { return Date(timeIntervalSince1970: num / 1000.0) }
            if num > 1_000_000_000 { return Date(timeIntervalSince1970: num) }
        }
        if let num = value as? Int {
            let d = Double(num)
            if d > 1_000_000_000_000 { return Date(timeIntervalSince1970: d / 1000.0) }
            if d > 1_000_000_000 { return Date(timeIntervalSince1970: d) }
        }
        if let str = value as? String, !str.isEmpty {
            let iso1 = ISO8601DateFormatter()
            iso1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso1.date(from: str) { return d }
            let iso2 = ISO8601DateFormatter()
            if let d = iso2.date(from: str) { return d }
            if let num = Double(str) { return parseDate(num) }
        }
        return nil
    }
}
