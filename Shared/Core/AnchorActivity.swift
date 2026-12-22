import Foundation

enum AnchorText {
    static func headline(everything: Bool, count: Int) -> String {
        everything ? "Everything anchored" : "\(count) anchored"
    }

    static func line(everything: Bool, count: Int, until: Date?, calendar: Calendar = .current) -> String {
        let what = headline(everything: everything, count: count)
        guard let until else { return what }
        return "\(what) · lifts \(TimeFormat.clock(until, calendar: calendar))"
    }

    static let tagOnly = "Only your tag lifts it."
}

extension Policy {
    /// The Anchor's Live Activity: the hold that is on now, or the one a schedule promises
    /// next. Pure, so what the Lock Screen should be showing is decided here and tested here;
    /// `LiveActivityManager` only does the I/O.
    ///
    /// A promised hold is here because only a foreground app may *request* an activity, and a
    /// scheduled drop is performed by `MonitorExtension`, which may not. So the app asks for it
    /// ahead with `Activity.request(start:)` the way step 10 does for a window, and the drop
    /// simply updates the activity that is already waiting.
    struct AnchorActivity: Equatable {
        var droppedAt: Date
        var until: Date?
        var headline: String
        var held: String
        var anchorsEverything: Bool
        var startsAt: Date?

        var isScheduled: Bool { startsAt != nil }

        func shifted(by drift: TimeInterval) -> AnchorActivity {
            guard drift != 0 else { return self }
            var copy = self
            copy.droppedAt = droppedAt.addingTimeInterval(drift)
            copy.until = until?.addingTimeInterval(drift)
            copy.startsAt = startsAt?.addingTimeInterval(drift)
            return copy
        }
    }

    static func anchorActivity(config: Config, now: Date, calendar: Calendar = .current) -> AnchorActivity? {
        let anchor = config.anchor
        if anchor.isHolding(at: now) {
            return AnchorActivity(
                droppedAt: anchor.anchoredAt ?? now,
                until: anchor.until,
                headline: AnchorText.headline(everything: anchor.anchorsEverything, count: anchor.count),
                held: anchor.heldDescription,
                anchorsEverything: anchor.anchorsEverything,
                startsAt: nil
            )
        }
        guard anchor.hasSomethingToHold, anchor.isPaired,
              let next = nextScheduledDrop(anchor.schedules, after: now, calendar: calendar)
        else { return nil }
        return AnchorActivity(
            droppedAt: next.at,
            until: next.schedule.liftDate(afterDropAt: next.at, calendar: calendar),
            headline: AnchorText.headline(everything: anchor.anchorsEverything, count: anchor.count),
            held: anchor.heldDescription,
            anchorsEverything: anchor.anchorsEverything,
            startsAt: next.at
        )
    }

    static func nextScheduledDrop(
        _ schedules: [AnchorSchedule], after now: Date, calendar: Calendar = .current
    ) -> (schedule: AnchorSchedule, at: Date)? {
        schedules
            .compactMap { schedule in schedule.nextDrop(after: now, calendar: calendar).map { (schedule, $0) } }
            .min { $0.1 < $1.1 }
    }
}
