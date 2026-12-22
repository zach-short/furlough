import Foundation

enum Record {
    static let retainedDays = 60

    // MARK: - Writing

    static func accumulate(_ state: inout SharedState, now: Date, calendar: Calendar = .current) {
        guard let stamp = state.runtime.recordedThrough, stamp < now else {
            state.runtime.recordedThrough = now
            return
        }
        let earliest = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let from = max(stamp, earliest)
        let minutes = (now.timeIntervalSince(from) / 60).rounded(.down)
        guard minutes >= 1 else { return }
        let to = from.addingTimeInterval(minutes * 60)

        for slice in slices(from: from, to: to, config: state.config, calendar: calendar) {
            let count = Int((slice.end.timeIntervalSince(slice.start) / 60).rounded())
            guard count > 0 else { continue }
            var day = state.runtime.days[Policy.dayKey(slice.start, calendar: calendar)] ?? DayRecord()
            for target in state.config.targets {
                let status = Policy.status(
                    of: target, config: state.config, runtime: state.runtime,
                    now: slice.start, calendar: calendar
                )
                var entry = day.targets[target.id.uuidString] ?? TargetDay()
                switch status {
                case .open:
                    entry.openMinutes += count
                case .anchored:
                    entry.shieldedMinutes += count
                    entry.anchoredMinutes += count
                case .blockedAllDay, .exhausted, .closed:
                    entry.shieldedMinutes += count
                case .unconfigured:
                    continue
                }
                day.targets[target.id.uuidString] = entry
            }
            state.runtime.days[Policy.dayKey(slice.start, calendar: calendar)] = day
        }
        state.runtime.recordedThrough = to
        prune(&state.runtime.days, on: now, calendar: calendar)
    }

    static func markSpent(_ id: UUID, in state: inout SharedState, now: Date, calendar: Calendar = .current) {
        edit(id, in: &state, on: now, calendar: calendar) { $0.spent = true }
    }

    static func markWarned(_ id: UUID, in state: inout SharedState, now: Date, calendar: Calendar = .current) {
        edit(id, in: &state, on: now, calendar: calendar) { $0.warned = true }
    }

    /// Queues a loosening and counts it in one call. Every append meant to be saved must go
    /// through here — a bare `state.pending.append` is only correct on a throwaway state used
    /// to ask "would this fit?" (see `ActivityLimit.projecting`); anywhere else it silently
    /// skips the count.
    static func queue(
        _ change: PendingChange, in state: inout SharedState, now: Date, calendar: Calendar = .current
    ) {
        state.pending.append(change)
        edit(day: now, in: &state, calendar: calendar) { $0.queued += 1 }
    }

    static func noteCancelled(
        _ count: Int = 1, in state: inout SharedState, now: Date, calendar: Calendar = .current
    ) {
        guard count > 0 else { return }
        edit(day: now, in: &state, calendar: calendar) { $0.cancelled += count }
    }

    static func noteLanded(
        _ count: Int = 1, in state: inout SharedState, now: Date, calendar: Calendar = .current
    ) {
        guard count > 0 else { return }
        edit(day: now, in: &state, calendar: calendar) { $0.landed += count }
    }

    /// The Anchor was released; call before clearing `anchor.anchoredAt`. Recorded whole on the
    /// day it ended, so a stretch spanning midnight stays one number.
    static func noteAnchorReleased(_ state: inout SharedState, now: Date, calendar: Calendar = .current) {
        guard let since = state.config.anchor.anchoredAt, now > since else { return }
        let minutes = Int(now.timeIntervalSince(since) / 60)
        guard minutes > 0 else { return }
        edit(day: now, in: &state, calendar: calendar) {
            $0.longestAnchorMinutes = max($0.longestAnchorMinutes, minutes)
        }
    }

    static func prune(_ days: inout [String: DayRecord], on now: Date, calendar: Calendar = .current) {
        guard let oldest = calendar.date(byAdding: .day, value: -(retainedDays - 1), to: now) else { return }
        let cutoff = Policy.dayKey(oldest, calendar: calendar)
        days = days.filter { $0.key >= cutoff }
    }

    // MARK: - Reading

    struct Card: Equatable {
        var streakDays = 0
        var brokeYesterday = false
        var shieldedMinutes = 0
        var anchoredMinutes = 0
        var cancelled = 0
        var landed = 0
        var longestAnchorMinutes = 0
        var recordedDays = 0

        var isEmpty: Bool {
            recordedDays == 0 || (shieldedMinutes == 0 && cancelled == 0 && landed == 0 && longestAnchorMinutes == 0)
        }
    }

    static func card(_ state: SharedState, now: Date, calendar: Calendar = .current) -> Card {
        let days = state.runtime.days
        var card = Card()
        card.streakDays = streak(days, upTo: now, calendar: calendar)
        card.brokeYesterday = brokeYesterday(days, upTo: now, calendar: calendar)
        for key in weekKeys(upTo: now, calendar: calendar) {
            guard let day = days[key] else { continue }
            for entry in day.targets.values {
                card.shieldedMinutes += entry.shieldedMinutes
                card.anchoredMinutes += entry.anchoredMinutes
            }
        }
        for day in days.values {
            card.cancelled += day.cancelled
            card.landed += day.landed
            card.longestAnchorMinutes = max(card.longestAnchorMinutes, day.longestAnchorMinutes)
        }
        if state.config.anchor.isAnchored, let since = state.config.anchor.anchoredAt, now > since {
            card.longestAnchorMinutes = max(card.longestAnchorMinutes, Int(now.timeIntervalSince(since) / 60))
        }
        card.recordedDays = days.count
        return card
    }

    static func streak(_ days: [String: DayRecord], upTo now: Date, calendar: Calendar = .current) -> Int {
        guard let earliest = days.keys.min() else { return 0 }
        var count = 0
        var day = calendar.startOfDay(for: now)
        while Policy.dayKey(day, calendar: calendar) >= earliest {
            if spentAnything(days[Policy.dayKey(day, calendar: calendar)]) { break }
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    static func brokeYesterday(_ days: [String: DayRecord], upTo now: Date, calendar: Calendar = .current) -> Bool {
        guard !spentAnything(days[Policy.dayKey(now, calendar: calendar)]),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        else { return false }
        return spentAnything(days[Policy.dayKey(yesterday, calendar: calendar)])
    }

    static func lastSevenDayKeys(before now: Date, calendar: Calendar = .current) -> [String] {
        var keys: [String] = []
        var day = calendar.startOfDay(for: now)
        for _ in 0..<7 {
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
            keys.append(Policy.dayKey(day, calendar: calendar))
        }
        return keys
    }

    static func weekKeys(upTo now: Date, calendar: Calendar = .current) -> [String] {
        var day = calendar.startOfDay(for: now)
        var keys: [String] = []
        while keys.count < 7 {
            keys.append(Policy.dayKey(day, calendar: calendar))
            if calendar.component(.weekday, from: day) == calendar.firstWeekday { break }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return keys
    }

    // MARK: - Copy

    static func streakLine(_ card: Card) -> String {
        if card.streakDays == 0 { return "Not today." }
        if card.brokeYesterday {
            return card.streakDays == 1 ? "Back to day one." : "\(card.streakDays) days, after a break."
        }
        return card.streakDays == 1 ? "1 day, so far." : "\(card.streakDays) days in a row."
    }

    static func shieldedLine(_ card: Card) -> String {
        card.shieldedMinutes > 0 ? TimeFormat.budget(card.shieldedMinutes) : "Nothing held shut yet."
    }

    static func anchoredLine(_ card: Card) -> String? {
        card.anchoredMinutes > 0 ? TimeFormat.budget(card.anchoredMinutes) : nil
    }

    static func looseningLine(_ card: Card) -> String {
        if card.cancelled == 0 && card.landed == 0 { return "Nothing has waited yet." }
        let cancelled = card.cancelled == 1 ? "1 cancelled" : "\(card.cancelled) cancelled"
        let landed = card.landed == 1 ? "1 landed" : "\(card.landed) landed"
        return "\(cancelled), \(landed)"
    }

    static func anchorLine(_ card: Card) -> String {
        card.longestAnchorMinutes > 0 ? TimeFormat.budget(card.longestAnchorMinutes) : "Never anchored."
    }

    // MARK: - The week as bars

    struct DayBar: Equatable, Identifiable {
        var id: String { key }
        var key: String
        var weekday: Int
        var shieldedMinutes = 0
        var fraction: Double = 0
        var isToday = false
    }

    static func week(_ days: [String: DayRecord], upTo now: Date, calendar: Calendar = .current) -> [DayBar] {
        var bars: [DayBar] = []
        let today = calendar.startOfDay(for: now)
        for ago in stride(from: 6, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -ago, to: today) else { continue }
            let key = Policy.dayKey(date, calendar: calendar)
            let minutes = (days[key]?.targets.values).map { $0.reduce(0) { $0 + $1.shieldedMinutes } } ?? 0
            bars.append(DayBar(
                key: key,
                weekday: Policy.weekday(date, calendar: calendar),
                shieldedMinutes: minutes,
                isToday: ago == 0
            ))
        }
        let tallest = bars.map(\.shieldedMinutes).max() ?? 0
        guard tallest > 0 else { return bars }
        for index in bars.indices {
            bars[index].fraction = Double(bars[index].shieldedMinutes) / Double(tallest)
        }
        return bars
    }

    // MARK: - The weekly digest

    struct Digest: Equatable {
        var title: String
        var body: String
    }

    static func weeklyDigest(
        _ days: [String: DayRecord], upTo now: Date, calendar: Calendar = .current
    ) -> Digest? {
        let lastWholeDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        var card = Card()
        card.streakDays = streak(days, upTo: lastWholeDay, calendar: calendar)
        card.brokeYesterday = brokeYesterday(days, upTo: lastWholeDay, calendar: calendar)
        for key in lastSevenDayKeys(before: now, calendar: calendar) {
            guard let day = days[key] else { continue }
            for entry in day.targets.values {
                card.shieldedMinutes += entry.shieldedMinutes
                card.anchoredMinutes += entry.anchoredMinutes
            }
            card.cancelled += day.cancelled
            card.landed += day.landed
        }
        guard card.shieldedMinutes > 0 || card.cancelled > 0 || card.landed > 0 else { return nil }
        var lines = ["No budget spent: \(streakLine(card))"]
        if card.shieldedMinutes > 0 {
            let anchored = anchoredLine(card).map { " · \($0) anchored" } ?? ""
            lines.append("Held shut: \(shieldedLine(card))\(anchored)")
        }
        if card.cancelled > 0 || card.landed > 0 {
            lines.append("Loosenings: \(looseningLine(card))")
        }
        return Digest(title: "Last week", body: lines.joined(separator: "\n"))
    }

    static func rangeLine(_ card: Card) -> String {
        let days = min(card.recordedDays, retainedDays)
        let counted = days == 1 ? "1 day" : "\(days) days"
        return "Held shut counts this week. Loosenings and the anchor are the \(counted) on "
            + "record; Furlough keeps \(retainedDays) days and forgets the rest."
    }

    // MARK: - Private

    private static func spentAnything(_ day: DayRecord?) -> Bool {
        day?.targets.values.contains { $0.spent } ?? false
    }

    private static func edit(
        _ id: UUID, in state: inout SharedState, on now: Date, calendar: Calendar,
        _ body: (inout TargetDay) -> Void
    ) {
        edit(day: now, in: &state, calendar: calendar) { day in
            var entry = day.targets[id.uuidString] ?? TargetDay()
            body(&entry)
            day.targets[id.uuidString] = entry
        }
    }

    private static func edit(
        day now: Date, in state: inout SharedState, calendar: Calendar, _ body: (inout DayRecord) -> Void
    ) {
        let key = Policy.dayKey(now, calendar: calendar)
        var day = state.runtime.days[key] ?? DayRecord()
        body(&day)
        state.runtime.days[key] = day
        prune(&state.runtime.days, on: now, calendar: calendar)
    }

    private static func slices(
        from: Date, to: Date, config: Config, calendar: Calendar
    ) -> [(start: Date, end: Date)] {
        var slices: [(start: Date, end: Date)] = []
        var cursor = from
        while cursor < to, slices.count < 128 {
            let next = Policy.nextTransition(config: config, after: cursor, calendar: calendar)
            let end = min(next, to)
            guard end > cursor else { break }
            slices.append((cursor, end))
            cursor = end
        }
        return slices
    }
}
