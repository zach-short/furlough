import Foundation

struct AnchorSchedule: Codable, Hashable, Identifiable {
    var id = UUID()
    var minuteOfDay: Int
    var days: Weekdays = .all
    var liftMinuteOfDay: Int?

    func applies(on weekday: Int) -> Bool { days.contains(weekday: weekday) }

    static func holdMinutes(drop: Int, lift: Int) -> Int {
        ((lift - drop) % Furlough.minutesPerDay + Furlough.minutesPerDay) % Furlough.minutesPerDay
    }

    func liftDate(afterDropAt dropped: Date, calendar: Calendar = .current) -> Date? {
        guard let lift = liftMinuteOfDay else { return nil }
        let sameDay = Policy.date(atMinute: lift, of: dropped, calendar: calendar)
        if sameDay > dropped { return sameDay }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: dropped) ?? dropped
        return Policy.date(atMinute: lift, of: tomorrow, calendar: calendar)
    }

    func nextDrop(after now: Date, calendar: Calendar = .current) -> Date? {
        guard !days.isEmpty else { return nil }
        for ahead in 0...7 {
            let day = calendar.date(byAdding: .day, value: ahead, to: now) ?? now
            guard applies(on: Policy.weekday(day, calendar: calendar)) else { continue }
            let drop = Policy.date(atMinute: minuteOfDay, of: day, calendar: calendar)
            if drop > now { return drop }
        }
        return nil
    }
}

extension Array where Element == AnchorSchedule {
    func nextDrop(after now: Date, calendar: Calendar = .current) -> Date? {
        compactMap { $0.nextDrop(after: now, calendar: calendar) }.min()
    }
}

extension AnchorProfile {
    func isHolding(at now: Date) -> Bool {
        guard isAnchored else { return false }
        guard let until else { return true }
        return until > now
    }

    func blocks(_ kind: TargetKind, at now: Date) -> Bool { isHolding(at: now) && holds(kind) }
}

extension Config {
    var anchorDelayHours: Int {
        let held = targets.filter { target in target.kinds.contains { anchor.holds($0) } }
        return held.map { delayHours(for: $0) }.max() ?? delayHours(for: nil)
    }
}

extension Policy {
    enum DropRefusal: Equatable {
        case alreadyAnchored
        case nothingToAnchor
        case tooSoon
        case noList
        case noPhone
        case noCloud

        var message: String {
            switch self {
            case .alreadyAnchored: "Already anchored."
            case .nothingToAnchor: "Choose apps and pair a tag first."
            case .tooSoon: "Give it at least \(Furlough.minimumWindowMinutes) minutes."
            case .noList: "Choose what the anchor holds first."
            case .noPhone: "No iPhone is on the link with this Mac. Only an iPhone's tag can release an anchor dropped here, so Furlough will not lock this Mac until one is — link both under Settings > Devices, then Drop anchor."
            case .noCloud: AnchorSync.cutOffWarning
            }
        }
    }

    static func drop(_ config: inout Config, now: Date, until: Date? = nil) -> DropRefusal? {
        liftExpiredAnchor(&config, now: now)
        guard config.anchor.canAnchor else {
            return config.anchor.isAnchored ? .alreadyAnchored : .nothingToAnchor
        }
        if let until, until < now.addingTimeInterval(TimeInterval(Furlough.minimumWindowMinutes * 60)) {
            return .tooSoon
        }
        config.anchor.isAnchored = true
        config.anchor.anchoredAt = now
        config.anchor.until = until
        config.anchor.sequence += 1
        return nil
    }

    @discardableResult
    static func scheduledDrop(_ config: inout Config, minute: Int, now: Date, calendar: Calendar = .current) -> AnchorSchedule? {
        liftExpiredAnchor(&config, now: now)
        let weekday = weekday(now, calendar: calendar)
        guard let schedule = config.anchor.schedules.first(where: { $0.minuteOfDay == minute && $0.applies(on: weekday) }),
              config.anchor.hasSomethingToHold, config.anchor.isPaired
        else { return nil }
        let dropped = date(atMinute: minute, of: now, calendar: calendar)
        let lift = schedule.liftDate(afterDropAt: dropped, calendar: calendar)
        if let lift, lift <= now { return nil }
        if config.anchor.isAnchored {
            let tighter = tighterUntil(config.anchor.until, lift)
            guard tighter != config.anchor.until else { return nil }
            config.anchor.until = tighter
            config.anchor.sequence += 1
            return schedule
        }
        config.anchor.isAnchored = true
        config.anchor.anchoredAt = now
        config.anchor.until = lift
        config.anchor.sequence += 1
        return schedule
    }

    static func tighterUntil(_ a: Date?, _ b: Date?) -> Date? {
        guard let a, let b else { return nil }
        return max(a, b)
    }

    @discardableResult
    static func liftExpiredAnchor(_ config: inout Config, now: Date) -> Bool {
        guard config.anchor.isAnchored, let until = config.anchor.until, until <= now else { return false }
        config.anchor.isAnchored = false
        config.anchor.anchoredAt = nil
        config.anchor.until = nil
        return true
    }

    static func classify(newSchedules new: [AnchorSchedule], against old: [AnchorSchedule]) -> ChangeClass {
        for schedule in old {
            for weekday in 1...7 where schedule.applies(on: weekday) {
                let kept = new.contains { candidate in
                    candidate.minuteOfDay == schedule.minuteOfDay
                        && candidate.applies(on: weekday)
                        && liftIsNoEarlier(candidate.liftMinuteOfDay, than: schedule.liftMinuteOfDay, drop: schedule.minuteOfDay)
                }
                if !kept { return .loosening }
            }
        }
        return .tightening
    }

    private static func liftIsNoEarlier(_ candidate: Int?, than old: Int?, drop: Int) -> Bool {
        guard let old else { return candidate == nil }
        guard let candidate else { return true }
        return AnchorSchedule.holdMinutes(drop: drop, lift: candidate) >= AnchorSchedule.holdMinutes(drop: drop, lift: old)
    }
}
