import Foundation

enum Store {
    static let folder: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WERouter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir
    }()

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write<T: Encodable>(_ value: T, _ name: String) {
        try? JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}

/// Daily totals built from the "used" figure of the WE account.
struct UsageLog: Codable {
    var lastUsed: Double?
    var lastDate: Date?
    /// Bytes used per day.
    var days: [String: UInt64] = [:]

    static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    mutating func add(used: Double, now: Date = Date()) {
        defer { lastUsed = used; lastDate = now }
        guard let old = lastUsed, let date = lastDate, now.timeIntervalSince(date) < 129_600 else { return }
        // A smaller figure means the plan renewed.
        let gigabytes = used >= old ? used - old : used
        days[Self.key(now), default: 0] += UInt64(max(0, gigabytes) * 1_000_000_000)
    }
}

struct SpeedRecord: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var down: Double
    var up: Double
    var ping: Double
}

func bytesText(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / 1_000_000_000
    if gb >= 1 { return String(format: "%.2f GB", gb) }
    return String(format: "%.0f MB", Double(bytes) / 1_000_000)
}
