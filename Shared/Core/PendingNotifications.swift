import Foundation
import UserNotifications

struct PlannedNotification: Equatable, Identifiable, Sendable {
    var id: String
    var kind: NotificationKind
    var title: String
    var body: String
    var fireAt: Date
}

enum PendingNotifications {
    static let prefix = "furlough.pending."
    static let lead: TimeInterval = 3600
    static let digestPrefix = prefix + "digest."

    static func plan(
        state: SharedState,
        now: Date,
        drift: TimeInterval = 0,
        muted: Set<NotificationKind> = [],
        calendar: Calendar = .current
    ) -> [PlannedNotification] {
        let planned = weeklyDigests(state: state, now: now, drift: drift, calendar: calendar)
        + state.pending
            .filter { $0.effectiveAt > now }
            .sorted { $0.effectiveAt < $1.effectiveAt }
            .flatMap { change -> [PlannedNotification] in
                let what = describe(change, in: state.config, calendar: calendar)
                var planned: [PlannedNotification] = []
                let warnAt = change.effectiveAt.addingTimeInterval(-lead)
                if warnAt > now {
                    planned.append(PlannedNotification(
                        id: id(change, .warning),
                        kind: .looseningWarning,
                        title: "Loosening lands in an hour",
                        body: "\(what) Cancel it in Furlough until then.",
                        fireAt: warnAt.addingTimeInterval(drift)
                    ))
                }
                planned.append(PlannedNotification(
                    id: id(change, .landed),
                    kind: .looseningLanded,
                    title: "Change landed",
                    body: what,
                    fireAt: change.effectiveAt.addingTimeInterval(drift)
                ))
                return planned
            }
        return planned.filter { !muted.contains($0.kind) }
    }

    private static func weeklyDigests(
        state: SharedState, now: Date, drift: TimeInterval, calendar: Calendar
    ) -> [PlannedNotification] {
        guard let next = nextDigestDate(after: now, calendar: calendar) else { return [] }
        guard let digest = Record.weeklyDigest(state.runtime.days, upTo: next, calendar: calendar) else { return [] }
        return [PlannedNotification(
            id: digestPrefix + fingerprint(digest.title + digest.body),
            kind: .weeklyDigest,
            title: digest.title,
            body: digest.body,
            fireAt: next.addingTimeInterval(drift)
        )]
    }

    static func nextDigestDate(after now: Date, calendar: Calendar = .current) -> Date? {
        var parts = DateComponents()
        parts.weekday = Furlough.digestWeekday
        parts.hour = Furlough.digestHour
        parts.minute = 0
        parts.second = 0
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// A fingerprint stable across launches (Swift's `hashValue` is seeded per process and
    /// would reschedule the same digest forever). FNV-1a, 64-bit, base 36.
    static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 36)
    }

    enum Moment: String { case warning, landed }

    static func id(_ change: PendingChange, _ moment: Moment) -> String {
        "\(prefix)\(change.id.uuidString).\(moment.rawValue)"
    }

    static func describe(_ change: PendingChange, in config: Config, calendar: Calendar = .current) -> String {
        switch change.kind {
        case .setRule(let targetID, let rule):
            let name = config.target(id: targetID)?.displayName ?? "An app"
            return "\(name): \(TimeFormat.rule(rule, calendar: calendar))."
        case .removeTarget(let targetID):
            let name = config.target(id: targetID)?.displayName ?? "An app"
            return "\(name) will no longer be limited."
        case .setDelay(let hours):
            return "The delay before a loosening lands becomes \(TimeFormat.delay(hours: hours))."
        case .setUtility(let targetID, let level):
            let name = config.target(id: targetID)?.displayName ?? "An app"
            var config = config
            if let index = config.targets.firstIndex(where: { $0.id == targetID }) {
                config.targets[index].utilityLevel = level
            }
            let hours = config.delayHours(forTargetID: targetID)
            return "\(name) becomes \(level.label.lowercased()), so its loosenings will wait \(TimeFormat.delay(hours: hours))."
        case .unlink(let targetID, let kind):
            let name = config.target(id: targetID)?.displayName ?? "An app"
            let half = kind.hostName ?? "its other half"
            return "\(half) stops being blocked with \(name)."
        case .setAnchorSchedules(let schedules):
            return "The anchor's schedule becomes: \(TimeFormat.anchorSchedules(schedules, calendar: calendar))."
        }
    }

    static func sync(
        state: SharedState,
        now: Date,
        drift: TimeInterval = 0,
        muted: Set<NotificationKind> = NotificationPreferences.muted,
        calendar: Calendar = .current
    ) {
        let planned = plan(state: state, now: now, drift: drift, muted: muted, calendar: calendar)
        UNUserNotificationCenter.current().getPendingNotificationRequests { existing in
            let scheduled = Set(existing.map(\.identifier).filter { $0.hasPrefix(prefix) })
            apply(planned, alreadyScheduled: scheduled, calendar: calendar)
        }
    }

    private static func apply(_ planned: [PlannedNotification], alreadyScheduled: Set<String>, calendar: Calendar) {
        let center = UNUserNotificationCenter.current()
        let stale = alreadyScheduled.subtracting(planned.map(\.id))
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(stale)) }

        for note in planned where !alreadyScheduled.contains(note.id) {
            let content = UNMutableNotificationContent()
            content.title = note.title
            content.body = note.body
            content.sound = .default
            if let category = AnchorOffer.category(for: note.kind) { content.categoryIdentifier = category }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: note.fireAt)
            let request = UNNotificationRequest(
                identifier: note.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            center.add(request) { error in
                if let error { SharedStore.log("notification failed: \(error.localizedDescription)") }
            }
        }
    }
}

enum Notifier {
    static func post(id: String, kind: NotificationKind, title: String, body: String) {
        guard NotificationPreferences.isOn(kind) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let category = AnchorOffer.category(for: kind) { content.categoryIdentifier = category }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { SharedStore.log("notification failed: \(error.localizedDescription)") }
        }
    }
}
