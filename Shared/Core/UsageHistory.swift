import Foundation

struct UsageHistory: Codable, Equatable {
    static let retainedDays = 14

    static let storeKey = "furlough.mac.usageHistory.v1"

    var days: [String: [UUID: Double]] = [:]

    init(days: [String: [UUID: Double]] = [:]) {
        self.days = days
    }

    // MARK: - Writing

    mutating func record(_ seconds: [UUID: Double], on dayKey: String) {
        guard !seconds.isEmpty else { return }
        days[dayKey] = seconds
    }

    mutating func prune(on now: Date, calendar: Calendar = .current) {
        guard let oldest = calendar.date(byAdding: .day, value: -(Self.retainedDays - 1), to: now) else { return }
        let cutoff = Policy.dayKey(oldest, calendar: calendar)
        days = days.filter { $0.key >= cutoff }
    }

    // MARK: - Reading

    struct Total: Equatable, Identifiable {
        var id: UUID { targetID }
        var targetID: UUID
        var minutes: Int
        var fraction: Double = 0
    }

    struct DayBar: Equatable, Identifiable {
        var id: String { key }
        var key: String
        var weekday: Int
        var minutes = 0
        var fraction: Double = 0
        var isToday = false
    }

    func minutes(for id: UUID, on dayKey: String) -> Int {
        Int((days[dayKey]?[id] ?? 0) / 60)
    }

    func minutes(for id: UUID) -> Int {
        Int(days.values.reduce(0) { $0 + ($1[id] ?? 0) } / 60)
    }

    var totalMinutes: Int {
        Int(days.values.reduce(0) { $0 + $1.values.reduce(0, +) } / 60)
    }

    var recordedDays: Int { days.values.filter { !$0.isEmpty }.count }

    var isEmpty: Bool { totalMinutes == 0 }

    func totals(for order: [UUID]) -> [Total] {
        var totals = order
            .map { Total(targetID: $0, minutes: minutes(for: $0)) }
            .filter { $0.minutes > 0 }
            .sorted { ($0.minutes, $0.targetID.uuidString) > ($1.minutes, $1.targetID.uuidString) }
        let tallest = totals.first?.minutes ?? 0
        guard tallest > 0 else { return totals }
        for index in totals.indices {
            totals[index].fraction = Double(totals[index].minutes) / Double(tallest)
        }
        return totals
    }

    func minutes(overLast days: Int, upTo now: Date, calendar: Calendar = .current) -> Int {
        let today = calendar.startOfDay(for: now)
        var seconds: Double = 0
        for ago in 0..<max(0, days) {
            guard let date = calendar.date(byAdding: .day, value: -ago, to: today) else { continue }
            seconds += self.days[Policy.dayKey(date, calendar: calendar)]?.values.reduce(0, +) ?? 0
        }
        return Int(seconds / 60)
    }

    func bars(upTo now: Date, calendar: Calendar = .current) -> [DayBar] {
        var bars: [DayBar] = []
        let today = calendar.startOfDay(for: now)
        for ago in stride(from: Self.retainedDays - 1, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -ago, to: today) else { continue }
            let key = Policy.dayKey(date, calendar: calendar)
            let seconds = days[key]?.values.reduce(0, +) ?? 0
            bars.append(DayBar(
                key: key,
                weekday: Policy.weekday(date, calendar: calendar),
                minutes: Int(seconds / 60),
                isToday: ago == 0
            ))
        }
        let tallest = bars.map(\.minutes).max() ?? 0
        guard tallest > 0 else { return bars }
        for index in bars.indices {
            bars[index].fraction = Double(bars[index].minutes) / Double(tallest)
        }
        return bars
    }

    var rangeLine: String {
        switch recordedDays {
        case 0: "Nothing measured yet."
        case 1: "Today, on this Mac."
        default: "The last \(recordedDays) days, on this Mac."
        }
    }
}
