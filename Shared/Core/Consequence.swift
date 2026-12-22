import Foundation

enum Consequence {
    struct Preview: Equatable {
        var today: String
        var undoing: String
    }

    static func preview(
        rule: Rule,
        for target: Target?,
        config: Config,
        now: Date,
        calendar: Calendar = .current
    ) -> Preview? {
        guard rule.validationError == nil else { return nil }
        if let target, target.rule?.isEquivalent(to: rule) == true { return nil }
        guard Policy.classify(newRule: rule, against: target) == .tightening else { return nil }
        return Preview(
            today: today(rule: rule, now: now, calendar: calendar),
            undoing: undoing(for: target, config: config, now: now, calendar: calendar)
        )
    }

    static func today(rule: Rule, now: Date, calendar: Calendar = .current) -> String {
        guard rule.isEverAllowed else { return "Blocked all day, every day." }
        let weekday = Policy.weekday(now, calendar: calendar)
        let budget = rule.limit(on: weekday).map { TimeFormat.budget($0) }
        if rule.isAllDay {
            guard let budget else { return "Open all day." }
            return "Open all day, up to \(budget). Once that is gone, blocked until midnight."
        }
        let spans = openSpans(in: rule, on: weekday, calendar: calendar)
        guard !spans.isEmpty else {
            guard let next = Policy.nextOpen(in: rule, afterWeekday: weekday) else {
                return "Blocked all day, every day."
            }
            return "Blocked all day today. Opens \(TimeFormat.nextOpen(next, from: now, calendar: calendar))."
        }
        let allowance = budget.map { ", up to \($0)" } ?? ""
        return "Open \(list(spans)) today\(allowance). Blocked the rest of the day."
    }

    private static func openSpans(in rule: Rule, on weekday: Int, calendar: Calendar) -> [String] {
        rule.windows(on: weekday).map { window in
            let end = Policy.end(of: window, in: rule, on: weekday)
            return "\(TimeFormat.minute(window.startMinute, calendar: calendar))–\(TimeFormat.until(end, calendar: calendar))"
        }
    }

    static func undoing(
        for target: Target?,
        config: Config,
        now: Date,
        calendar: Calendar = .current
    ) -> String {
        let full = TimeFormat.delay(hours: config.fullDelayHours(for: target))
        let window = "\(Furlough.undoWindowMinutes) minutes"
        let subject = target?.rule == nil ? "Removing it" : "Loosening it"
        guard config.isInTrial, let ends = config.trialEndsAt else {
            return "You can undo this for \(window) after saving. After that, \(subject.lowercased()) takes \(full)."
        }
        let capped = TimeFormat.delay(hours: config.delayHours(for: target))
        let day = TimeFormat.day(ends, calendar: calendar)
        return "Your first week runs to \(day): until then \(subject.lowercased()) takes \(capped), and after it, \(full)."
    }

    private static func list(_ spans: [String]) -> String {
        switch spans.count {
        case 0: ""
        case 1: spans[0]
        case 2: "\(spans[0]) and \(spans[1])"
        default: "\(spans.dropLast().joined(separator: ", ")) and \(spans[spans.count - 1])"
        }
    }
}
