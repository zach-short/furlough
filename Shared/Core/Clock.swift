import Foundation

struct ClockMark: Codable, Equatable {
    var wall: Date
    var uptime: TimeInterval
}

struct ZoneMark: Codable, Equatable {
    var identifier: String
    var movedAt: Date?
}

enum Clock {
    static let tolerance: TimeInterval = 10 * 60

    /// Uses `CLOCK_MONOTONIC` rather than `ProcessInfo.systemUptime`, since the latter stops
    /// counting while a Mac sleeps (an overnight lid-close would read as an 8-hour jump).
    static var uptime: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    static var mark: ClockMark { ClockMark(wall: .now, uptime: uptime) }

    struct Reading: Equatable {
        var now: Date
        var drift: TimeInterval

        var isTrusted: Bool { drift == 0 }

        func device(_ date: Date) -> Date { drift == 0 ? date : date.addingTimeInterval(drift) }

        func honest(_ date: Date) -> Date { drift == 0 ? date : date.addingTimeInterval(-drift) }
    }

    static func read(
        wall: Date = .now,
        uptime: TimeInterval = Clock.uptime,
        mark: ClockMark?,
        tolerance: TimeInterval = Clock.tolerance
    ) -> Reading {
        guard let mark, uptime >= mark.uptime else { return Reading(now: wall, drift: 0) }
        let projected = mark.wall.addingTimeInterval(uptime - mark.uptime)
        let drift = wall.timeIntervalSince(projected)
        return abs(drift) <= tolerance ? Reading(now: wall, drift: 0) : Reading(now: projected, drift: drift)
    }

    static func stamp(
        _ mark: ClockMark?,
        wall: Date = .now,
        uptime: TimeInterval = Clock.uptime
    ) -> ClockMark {
        let fresh = ClockMark(wall: wall, uptime: uptime)
        guard mark != nil else { return fresh }
        return read(wall: wall, uptime: uptime, mark: mark).isTrusted ? fresh : mark ?? fresh
    }

    static func describe(_ drift: TimeInterval) -> String {
        let total = Int(abs(drift).rounded())
        let (days, hours, minutes) = (total / 86_400, (total % 86_400) / 3600, (total % 3600) / 60)
        if days > 0 {
            if hours > 0 { return "\(days) d \(hours) h" }
            return days == 1 ? "1 day" : "\(days) days"
        }
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return "\(minutes) min"
    }

    // MARK: The time zone

    enum ZoneReading: Equatable {
        case settled
        case moved(from: String, until: Date)

        var isSettled: Bool { self == .settled }

        func heldCalendar(like current: Calendar = .current) -> Calendar? {
            guard case .moved(let from, _) = self, let zone = TimeZone(identifier: from),
                  zone.identifier != current.timeZone.identifier
            else { return nil }
            var held = current
            held.timeZone = zone
            return held
        }

        func dayCalendar(like current: Calendar = .current) -> Calendar {
            heldCalendar(like: current) ?? current
        }
    }

    static func zone(mark: ZoneMark?, current identifier: String, now: Date, hold: TimeInterval) -> ZoneReading {
        guard let mark, mark.identifier != identifier else { return .settled }
        let until = (mark.movedAt ?? now).addingTimeInterval(hold)
        return now < until ? .moved(from: mark.identifier, until: until) : .settled
    }

    static func stampZone(_ mark: ZoneMark?, current identifier: String, now: Date, hold: TimeInterval) -> ZoneMark {
        guard let mark, mark.identifier != identifier else { return ZoneMark(identifier: identifier) }
        guard let movedAt = mark.movedAt else { return ZoneMark(identifier: mark.identifier, movedAt: now) }
        return now < movedAt.addingTimeInterval(hold) ? mark : ZoneMark(identifier: identifier)
    }

    static func zoneName(_ identifier: String, locale: Locale = .current) -> String {
        if let name = TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: locale) { return name }
        let last = identifier.split(separator: "/").last.map(String.init) ?? identifier
        return last.replacingOccurrences(of: "_", with: " ")
    }

    static func describeMove(
        from held: String, to current: String, until: Date, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let time = TimeFormat.clock(until, calendar: calendar)
        let when: String
        if calendar.isDate(until, inSameDayAs: now) {
            when = time
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(until, inSameDayAs: tomorrow) {
            when = "\(time) tomorrow"
        } else {
            when = "\(time) on \(TimeFormat.day(until, calendar: calendar))"
        }
        return "Your time zone is now \(zoneName(current, locale: locale)). "
            + "Furlough is keeping \(zoneName(held, locale: locale)) until \(when)."
    }
}

extension SharedState {
    func clock(wall: Date = .now, uptime: TimeInterval = Clock.uptime) -> Clock.Reading {
        Clock.read(wall: wall, uptime: uptime, mark: runtime.clock)
    }

    var now: Date { clock().now }

    var zoneHold: TimeInterval { TimeInterval(config.delayHours(for: nil)) * 3600 }

    func zone(now: Date? = nil, current: TimeZone = .current) -> Clock.ZoneReading {
        Clock.zone(mark: runtime.zone, current: current.identifier, now: now ?? self.now, hold: zoneHold)
    }
}
