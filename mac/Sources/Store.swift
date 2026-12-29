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

struct DayUsage: Codable {
    var down: UInt64 = 0
    var up: UInt64 = 0
}

/// Daily totals built from the router's running byte counters.
struct UsageLog: Codable {
    var lastDown: UInt64?
    var lastUp: UInt64?
    var lastDate: Date?
    var days: [String: DayUsage] = [:]

    static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    mutating func add(down: UInt64, up: UInt64, now: Date = Date()) {
        defer { lastDown = down; lastUp = up; lastDate = now }
        guard let oldDown = lastDown, let oldUp = lastUp, let oldDate = lastDate,
              now.timeIntervalSince(oldDate) < 86_400 else { return }
        var day = days[Self.key(now)] ?? DayUsage()
        day.down += Self.delta(oldDown, down)
        day.up += Self.delta(oldUp, up)
        days[Self.key(now)] = day
    }

    /// A smaller value means the 32-bit counter wrapped, or the router restarted.
    static func delta(_ old: UInt64, _ new: UInt64) -> UInt64 {
        if new >= old { return new - old }
        let wrap: UInt64 = 1 << 32
        if old > wrap / 4 * 3 && old < wrap && new < wrap / 4 { return wrap - old + new }
        return 0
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
