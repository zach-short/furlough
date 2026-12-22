import Foundation
#if os(iOS) && !NO_SCREEN_TIME
import ManagedSettings
#endif

enum TargetStatus: Equatable {
    case anchored
    case unconfigured
    case blockedAllDay
    case open(until: Int)
    case exhausted(nextOpen: NextOpen?)
    case closed(nextOpen: NextOpen)

    var isAllowed: Bool {
        switch self {
        case .open, .unconfigured: true
        default: false
        }
    }
}

struct NextOpen: Equatable {
    var minuteOfDay: Int
    var daysAhead: Int

    var isToday: Bool { daysAhead == 0 }
    var isTomorrow: Bool { daysAhead == 1 }
    var isMidnight: Bool { daysAhead == 1 && minuteOfDay == 0 }
}

enum ChangeClass: Equatable {
    case tightening
    case loosening
}

enum UtilityPlan: Equatable {
    case unchanged
    case now
    case queue
}

#if os(iOS)
struct Decision {
    var allowedApps: Set<ApplicationToken> = []
    var allowedWeb: Set<WebDomainToken> = []
    var shieldedApps: Set<ApplicationToken> = []
    var shieldedWeb: Set<WebDomainToken> = []
    var categories: Set<ActivityCategoryToken> = []
    var filteredHosts: Set<String> = []
    var shieldsEverything = false
    var allowedHosts: Set<String> = []
    var statuses: [UUID: TargetStatus] = [:]

    /// Includes filter-blocked hosts: deleting Furlough clears the filter just like a shield,
    /// so `denyAppRemoval` needs to count them too.
    var isAnythingShielded: Bool {
        shieldsEverything || !shieldedApps.isEmpty || !shieldedWeb.isEmpty || !categories.isEmpty || !filteredHosts.isEmpty
    }

    var appCategoryPolicy: ShieldSettings.ActivityCategoryPolicy<Application>? {
        if shieldsEverything { return .all(except: allowedApps) }
        return categories.isEmpty ? nil : .specific(categories, except: allowedApps)
    }

    var webCategoryPolicy: ShieldSettings.ActivityCategoryPolicy<WebDomain>? {
        if shieldsEverything { return .all(except: allowedWeb) }
        return categories.isEmpty ? nil : .specific(categories, except: allowedWeb)
    }

    /// What `blockedByFilter` should be: nil, the closed typed hosts (`.specific`), or — with
    /// the anchor over everything — `.all(except:)` the allowlist. The filter reaches every
    /// browser (the shield may only reach Safari) and is the only way to let a typed host through.
    var webFilter: WebContentSettings.FilterPolicy? {
        if shieldsEverything {
            var allowed = Set(allowedHosts.map { WebDomain(domain: $0) })
            allowed.formUnion(allowedWeb.map { WebDomain(token: $0) })
            return .all(except: allowed)
        }
        return filteredHosts.isEmpty ? nil : .specific(Set(filteredHosts.map { WebDomain(domain: $0) }))
    }
}
#else
struct Decision {
    var blockedApps: Set<String> = []
    var blockedHosts: Set<String> = []
    var shieldsEverything = false
    var allowedApps: Set<String> = []
    var allowedHosts: Set<String> = []
    var statuses: [UUID: TargetStatus] = [:]

    var isAnythingShielded: Bool { shieldsEverything || !blockedApps.isEmpty || !blockedHosts.isEmpty }

    func blocks(app bundleID: String) -> Bool {
        if blockedApps.contains(bundleID) { return true }
        return shieldsEverything && !allowedApps.contains(bundleID)
    }

    func blocks(host: String) -> Bool {
        if blockedHosts.contains(where: { Hosts.matches(host, rule: $0) }) { return true }
        return shieldsEverything && !allowedHosts.contains { Hosts.matches(host, rule: $0) }
    }
}
#endif

enum Policy {
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    static func weekday(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.weekday, from: date)
    }

    static func daysAhead(of to: Date, from: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }

    static func date(atMinute minute: Int, of day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .minute, value: minute, to: start) ?? start
    }

    static func date(at next: NextOpen, from now: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: next.daysAhead, to: now) ?? now
        return date(atMinute: next.minuteOfDay, of: day, calendar: calendar)
    }

    static func windowFraction(start: Int, end: Int, now: Date, calendar: Calendar = .current) -> Double {
        let startDate = date(atMinute: start, of: now, calendar: calendar)
        let endDate = date(atMinute: end, of: now, calendar: calendar)
        let total = endDate.timeIntervalSince(startDate)
        guard total > 0 else { return 0 }
        return min(1, max(0, endDate.timeIntervalSince(now) / total))
    }

    // MARK: Pending changes

    @discardableResult
    static func applyDuePending(
        _ state: inout SharedState, now: Date? = nil, calendar: Calendar = .current
    ) -> Bool {
        let now = now ?? state.now
        var changed = Forgiveness.expire(&state.config, now: now)
        let due = state.pending
            .filter { $0.effectiveAt <= now }
            .sorted { $0.effectiveAt < $1.effectiveAt }
        guard !due.isEmpty else { return changed }
        for change in due {
            apply(change, to: &state.config)
        }
        state.pending.removeAll { $0.effectiveAt <= now }
        Record.noteLanded(due.count, in: &state, now: now, calendar: calendar)
        changed = true
        return changed
    }

    static func apply(_ change: PendingChange, to config: inout Config) {
        switch change.kind {
        case .setRule(let id, let rule):
            if let index = config.targets.firstIndex(where: { $0.id == id }) {
                config.targets[index].rule = rule
            }
        case .removeTarget(let id):
            config.targets.removeAll { $0.id == id }
        case .setDelay(let hours):
            config.loosenDelayHours = hours
        case .setUtility(let id, let level):
            if let index = config.targets.firstIndex(where: { $0.id == id }) {
                config.targets[index].utilityLevel = level
            }
        case .unlink(let id, let kind):
            if let index = config.targets.firstIndex(where: { $0.id == id }), config.targets[index].kind != kind {
                var remaining = config.targets[index].also ?? []
                remaining.removeAll { $0 == kind }
                config.targets[index].also = remaining.isEmpty ? nil : remaining
            }
        case .setAnchorSchedules(let schedules):
            config.anchor.schedules = schedules
        }
    }

    static func effectiveConfig(_ state: SharedState, now: Date) -> Config {
        var copy = state
        applyDuePending(&copy, now: now)
        return copy.config
    }

    static func classify(newRule: Rule?, against target: Target?) -> ChangeClass {
        let old = target?.rule ?? .unrestricted
        let new = newRule ?? .unrestricted
        return new.isTighterOrEqual(to: old) ? .tightening : .loosening
    }

    static func plan(utility level: Utility, for target: Target, queued: Bool) -> UtilityPlan {
        guard target.utility != level || queued else { return .unchanged }
        if target.utility == level { return .now }
        if target.rule == nil { return .now }
        return classify(newUtility: level, against: target) == .tightening ? .now : .queue
    }

    static func classify(newUtility: Utility, against target: Target?) -> ChangeClass {
        let old = target?.utility ?? .unset
        return newUtility.delayMultiplier >= old.delayMultiplier ? .tightening : .loosening
    }

    // MARK: Status

    static func status(
        of target: Target,
        config: Config,
        runtime: RuntimeState,
        now: Date,
        calendar: Calendar = .current
    ) -> TargetStatus {
        if config.isAnchored(target, at: now) { return .anchored }
        guard let rule = target.rule else { return .unconfigured }
        guard rule.isEverAllowed else { return .blockedAllDay }
        let minute = minuteOfDay(now, calendar: calendar)
        let weekday = weekday(now, calendar: calendar)
        if runtime.isExhausted(target.id, dayKey: dayKey(now, calendar: calendar)) {
            return .exhausted(nextOpen: nextOpen(in: rule, afterWeekday: weekday))
        }
        if let current = rule.window(containing: minute, on: weekday) {
            return .open(until: end(of: current, in: rule, on: weekday))
        }
        if let next = rule.windows(on: weekday).first(where: { $0.startMinute > minute }) {
            return .closed(nextOpen: NextOpen(minuteOfDay: next.startMinute, daysAhead: 0))
        }
        return .closed(nextOpen: nextOpen(in: rule, afterWeekday: weekday) ?? NextOpen(minuteOfDay: 0, daysAhead: 1))
    }

    static func end(of window: TimeWindow, in rule: Rule, on weekday: Int) -> Int {
        guard window.endMinute == Furlough.minutesPerDay,
              let morning = rule.continuation(after: weekday) else { return window.endMinute }
        return Furlough.minutesPerDay + morning.endMinute
    }

    static func picker(removes target: Target, selected: Set<TargetKind>) -> Bool {
        let tokenised = target.kinds.filter { !$0.isHost }
        guard !tokenised.isEmpty else { return false }
        return !tokenised.contains { selected.contains($0) }
    }

    static func close(of next: NextOpen, in target: Target, from now: Date, calendar: Calendar = .current) -> Date? {
        guard let rule = target.rule, !rule.isAllDay else { return nil }
        let weekday = weekday(now, calendar: calendar)
        let day = (weekday - 1 + next.daysAhead) % 7 + 1
        guard let window = rule.windows(on: day).first(where: { $0.startMinute == next.minuteOfDay })
        else { return nil }
        let openDay = calendar.date(byAdding: .day, value: next.daysAhead, to: now) ?? now
        return date(atMinute: end(of: window, in: rule, on: day), of: openDay, calendar: calendar)
    }

    static func nextOpen(in rule: Rule, afterWeekday weekday: Int) -> NextOpen? {
        guard rule.isEverAllowed else { return nil }
        for ahead in 1...7 {
            let day = (weekday - 1 + ahead) % 7 + 1
            if let first = rule.windows(on: day).first {
                return NextOpen(minuteOfDay: first.startMinute, daysAhead: ahead)
            }
        }
        return nil
    }

    #if os(iOS)
    /// Furlough's own token, if Screen Time has ever named it for `TokenCache` (data access,
    /// iOS 26.4+; see `UsageReader`). However Furlough's token ends up in a shield — picked
    /// directly, swept in by a category, or held by the anchor — blocking it would take away the
    /// one app that could undo the block, so `decide` scrubs it back out below, whenever it's
    /// resolvable.
    private static var ownToken: ApplicationToken? {
        guard let encoded = SharedStore.tokenCache()?.entries[Furlough.bundleID],
              let kind = try? JSONDecoder().decode(TargetKind.self, from: encoded),
              case .application(let token) = kind
        else { return nil }
        return token
    }

    static func decide(config: Config, runtime: RuntimeState, now: Date, calendar: Calendar = .current) -> Decision {
        decision(config: config, now: now, statuses: statuses(config: config, runtime: runtime, now: now, calendar: calendar))
    }

    static func decision(config: Config, now: Date, statuses: [UUID: TargetStatus]) -> Decision {
        var decision = Decision()
        for target in config.targets {
            let status = statuses[target.id] ?? .blockedAllDay
            decision.statuses[target.id] = status
            for kind in target.kinds {
                switch kind {
                case .application(let token):
                    if status.isAllowed { decision.allowedApps.insert(token) } else { decision.shieldedApps.insert(token) }
                case .webDomain(let token):
                    if status.isAllowed { decision.allowedWeb.insert(token) } else { decision.shieldedWeb.insert(token) }
                case .category(let token):
                    decision.categories.insert(token)
                case .host(let host):
                    if !status.isAllowed { decision.filteredHosts.insert(host) }
                }
            }
        }
        if config.anchor.isHolding(at: now) {
            switch config.anchor.scope {
            case .chosen:
                for kind in config.anchor.kinds {
                    switch kind {
                    case .application(let token):
                        decision.allowedApps.remove(token)
                        decision.shieldedApps.insert(token)
                    case .webDomain(let token):
                        decision.allowedWeb.remove(token)
                        decision.shieldedWeb.insert(token)
                    case .category(let token):
                        decision.categories.insert(token)
                    case .host(let host):
                        decision.filteredHosts.insert(host)
                    }
                }
            case .everythingExcept:
                decision.shieldsEverything = true
                var apps: Set<ApplicationToken> = []
                var web: Set<WebDomainToken> = []
                var hosts: Set<String> = []
                for kind in config.anchor.kinds {
                    switch kind {
                    case .application(let token): apps.insert(token)
                    case .webDomain(let token): web.insert(token)
                    case .host(let host): hosts.insert(host)
                    case .category: break
                    }
                }
                decision.allowedApps = apps.subtracting(decision.shieldedApps)
                decision.allowedWeb = web.subtracting(decision.shieldedWeb)
                decision.allowedHosts = hosts.subtracting(decision.filteredHosts)
            }
        }
        // Last word, after every rule and the anchor have had theirs: Furlough never shields
        // itself, by whatever route it got into the set.
        if let token = ownToken {
            decision.shieldedApps.remove(token)
            decision.allowedApps.insert(token)
        }
        return decision
    }
    #else
    static func decide(config: Config, runtime: RuntimeState, now: Date, calendar: Calendar = .current) -> Decision {
        decision(config: config, now: now, statuses: statuses(config: config, runtime: runtime, now: now, calendar: calendar))
    }

    static func decision(config: Config, now: Date, statuses: [UUID: TargetStatus]) -> Decision {
        var decision = Decision()
        for target in config.targets {
            let status = statuses[target.id] ?? .blockedAllDay
            decision.statuses[target.id] = status
            guard !status.isAllowed else { continue }
            for kind in target.kinds {
                switch kind {
                case .macApp(let bundleID): decision.blockedApps.insert(bundleID)
                case .host(let host): decision.blockedHosts.insert(host)
                }
            }
        }
        if config.anchor.isHolding(at: now) {
            switch config.anchor.scope {
            case .chosen:
                for kind in config.anchor.kinds {
                    switch kind {
                    case .macApp(let bundleID): decision.blockedApps.insert(bundleID)
                    case .host(let host): decision.blockedHosts.insert(host)
                    }
                }
            case .everythingExcept:
                decision.shieldsEverything = true
                for kind in config.anchor.kinds {
                    switch kind {
                    case .macApp(let bundleID) where !decision.blockedApps.contains(bundleID):
                        decision.allowedApps.insert(bundleID)
                    case .host(let host) where !decision.blockedHosts.contains(host):
                        decision.allowedHosts.insert(host)
                    default:
                        break
                    }
                }
            }
        }
        return decision
    }
    #endif

    static func statuses(config: Config, runtime: RuntimeState, now: Date, calendar: Calendar = .current) -> [UUID: TargetStatus] {
        Dictionary(uniqueKeysWithValues: config.targets.map { target in
            (target.id, status(of: target, config: config, runtime: runtime, now: now, calendar: calendar))
        })
    }

    // MARK: Two zones

    /// The shields while a time zone move is being held: decided once when the zone is settled,
    /// twice while it is not — once under the zone the device left, once under the one it is in
    /// — and folded to the tighter of the two. `decide` itself keeps its one calendar, so the
    /// tests can pin one; every shield-deriving caller goes through this instead.
    static func decide(
        config: Config, runtime: RuntimeState, now: Date, zone: Clock.ZoneReading, calendar: Calendar = .current
    ) -> Decision {
        decision(config: config, now: now, statuses: statuses(config: config, runtime: runtime, now: now, zone: zone, calendar: calendar))
    }

    static func statuses(
        config: Config, runtime: RuntimeState, now: Date, zone: Clock.ZoneReading, calendar: Calendar = .current
    ) -> [UUID: TargetStatus] {
        guard let held = zone.heldCalendar(like: calendar) else {
            return statuses(config: config, runtime: runtime, now: now, calendar: calendar)
        }
        let honoured = statuses(config: config, runtime: runtime, now: now, calendar: held)
        return statuses(config: config, runtime: runtime, now: now, calendar: calendar).reduce(into: [:]) { folded, entry in
            folded[entry.key] = tighter(honoured[entry.key] ?? entry.value, in: held, entry.value, in: calendar, now: now)
        }
    }

    static func status(
        of target: Target, config: Config, runtime: RuntimeState, now: Date, zone: Clock.ZoneReading,
        calendar: Calendar = .current
    ) -> TargetStatus {
        guard let held = zone.heldCalendar(like: calendar) else {
            return status(of: target, config: config, runtime: runtime, now: now, calendar: calendar)
        }
        return tighter(
            status(of: target, config: config, runtime: runtime, now: now, calendar: held), in: held,
            status(of: target, config: config, runtime: runtime, now: now, calendar: calendar), in: calendar,
            now: now
        )
    }

    static func dayKey(_ date: Date, zone: Clock.ZoneReading, calendar: Calendar = .current) -> String {
        dayKey(date, calendar: zone.dayCalendar(like: calendar))
    }

    static func nextTransition(config: Config, after now: Date, zone: Clock.ZoneReading, calendar: Calendar = .current) -> Date {
        let edge = nextTransition(config: config, after: now, calendar: calendar)
        guard let held = zone.heldCalendar(like: calendar) else { return edge }
        return min(edge, nextTransition(config: config, after: now, calendar: held))
    }

    static func tighter(_ a: TargetStatus, in aCal: Calendar, _ b: TargetStatus, in bCal: Calendar, now: Date) -> TargetStatus {
        switch (a, b) {
        case (.anchored, _), (_, .anchored):
            return .anchored
        case (.blockedAllDay, _), (_, .blockedAllDay):
            return .blockedAllDay
        case (.exhausted(let m), .exhausted(let n)):
            return .exhausted(nextOpen: later(m, in: aCal, n, in: bCal, now: now))
        case (.exhausted(let m), .closed(let n)):
            return .exhausted(nextOpen: later(m, in: aCal, n, in: bCal, now: now))
        case (.closed(let m), .exhausted(let n)):
            return .exhausted(nextOpen: later(m, in: aCal, n, in: bCal, now: now))
        case (.exhausted(let m), .open), (.exhausted(let m), .unconfigured):
            return .exhausted(nextOpen: m.map { rebase($0, from: aCal, into: bCal, now: now) })
        case (.open, .exhausted(let n)), (.unconfigured, .exhausted(let n)):
            return .exhausted(nextOpen: n)
        case (.closed(let m), .closed(let n)):
            return .closed(nextOpen: later(m, in: aCal, n, in: bCal, now: now) ?? n)
        case (.closed(let m), .open), (.closed(let m), .unconfigured):
            return .closed(nextOpen: rebase(m, from: aCal, into: bCal, now: now))
        case (.open, .closed(let n)), (.unconfigured, .closed(let n)):
            return .closed(nextOpen: n)
        case (.open(let t), .open(let u)):
            let closesA = date(atMinute: t, of: now, calendar: aCal)
            let closesB = date(atMinute: u, of: now, calendar: bCal)
            return .open(until: closesA < closesB ? rebase(minute: t, from: aCal, into: bCal, now: now) : u)
        case (.open(let t), .unconfigured):
            return .open(until: rebase(minute: t, from: aCal, into: bCal, now: now))
        case (.unconfigured, .open(let u)):
            return .open(until: u)
        case (.unconfigured, .unconfigured):
            return .unconfigured
        }
    }

    private static func later(_ m: NextOpen?, in aCal: Calendar, _ n: NextOpen?, in bCal: Calendar, now: Date) -> NextOpen? {
        guard let m, let n else { return nil }
        let opensA = date(at: m, from: now, calendar: aCal)
        let opensB = date(at: n, from: now, calendar: bCal)
        return opensA > opensB ? rebase(m, from: aCal, into: bCal, now: now) : n
    }

    private static func rebase(minute: Int, from aCal: Calendar, into bCal: Calendar, now: Date) -> Int {
        let instant = date(atMinute: minute, of: now, calendar: aCal)
        return bCal.dateComponents([.minute], from: bCal.startOfDay(for: now), to: instant).minute ?? minute
    }

    private static func rebase(_ next: NextOpen, from aCal: Calendar, into bCal: Calendar, now: Date) -> NextOpen {
        let instant = date(at: next, from: now, calendar: aCal)
        return NextOpen(
            minuteOfDay: minuteOfDay(instant, calendar: bCal),
            daysAhead: daysAhead(of: instant, from: now, calendar: bCal)
        )
    }

    static func nextTransition(config: Config, after now: Date, calendar: Calendar = .current) -> Date {
        let minute = minuteOfDay(now, calendar: calendar)
        let weekday = weekday(now, calendar: calendar)
        var candidates: [Int] = []
        for target in config.targets {
            guard let rule = target.rule, rule.isEverAllowed else { continue }
            for window in rule.windows(on: weekday) {
                if window.startMinute > minute { candidates.append(window.startMinute) }
                if window.endMinute > minute && window.endMinute < Furlough.minutesPerDay { candidates.append(window.endMinute) }
            }
        }
        let edge: Date
        if let soonest = candidates.min() {
            edge = date(atMinute: soonest, of: now, calendar: calendar)
        } else {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            edge = calendar.startOfDay(for: tomorrow)
        }
        if config.anchor.isHolding(at: now), let until = config.anchor.until, until < edge { return until }
        return edge
    }

    // MARK: Summary for widgets and Live Activities

    struct Summary: Equatable {
        var openNames: [String] = []
        var openUntil: Date?
        var openStart: Date?
        var openWarned = false
        var openBudgetMinutes: Int?
        /// When its warning fired, for a countdown to the budget running out — the only budget
        /// deadline iOS ever exposes.
        var openWarnedAt: Date?
        var allDayNames: [String] = []
        var allDayWarned = false
        var nextOpenAt: Date?
        var nextOpenUntil: Date?
        var nextOpenNames: [String] = []
        var nextOpenBudgetMinutes: Int?
        var nextOpenIsExhausted = false
        var blockedCount = 0
        var exhaustedCount = 0
        var unconfiguredCount = 0
        var pendingCount = 0
        var isAnchored = false
        var anchoredCount = 0
        var anchorsEverything = false
        var anchorUntil: Date?
        var canDropAnchor = false

        var isEmpty: Bool {
            openNames.isEmpty && allDayNames.isEmpty && nextOpenAt == nil && blockedCount == 0
                && unconfiguredCount == 0 && anchoredCount == 0 && !anchorsEverything
        }

        func shifted(by drift: TimeInterval) -> Summary {
            guard drift != 0 else { return self }
            var copy = self
            copy.openUntil = openUntil?.addingTimeInterval(drift)
            copy.openStart = openStart?.addingTimeInterval(drift)
            copy.openWarnedAt = openWarnedAt?.addingTimeInterval(drift)
            copy.nextOpenAt = nextOpenAt?.addingTimeInterval(drift)
            copy.anchorUntil = anchorUntil?.addingTimeInterval(drift)
            copy.nextOpenUntil = nextOpenUntil?.addingTimeInterval(drift)
            return copy
        }
    }

    static func summary(state: SharedState, now: Date, calendar: Calendar = .current) -> Summary {
        let config = effectiveConfig(state, now: now)
        return summary(
            state: state, config: config, now: now, calendar: calendar,
            statuses: statuses(config: config, runtime: state.runtime, now: now, calendar: calendar)
        )
    }

    static func summary(state: SharedState, now: Date, zone: Clock.ZoneReading, calendar: Calendar = .current) -> Summary {
        let config = effectiveConfig(state, now: now)
        return summary(
            state: state, config: config, now: now, calendar: calendar,
            statuses: statuses(config: config, runtime: state.runtime, now: now, zone: zone, calendar: calendar)
        )
    }

    private static func summary(
        state: SharedState, config: Config, now: Date, calendar: Calendar, statuses: [UUID: TargetStatus]
    ) -> Summary {
        var summary = Summary()
        summary.pendingCount = state.pending.filter { $0.effectiveAt > now }.count
        summary.isAnchored = config.anchor.isHolding(at: now)
        summary.anchoredCount = summary.isAnchored ? config.anchor.count : 0
        summary.anchorsEverything = summary.isAnchored && config.anchor.anchorsEverything
        summary.anchorUntil = summary.isAnchored ? config.anchor.until : nil
        summary.canDropAnchor = !summary.isAnchored && config.anchor.hasSomethingToHold && config.anchor.isPaired
        let minute = minuteOfDay(now, calendar: calendar)
        let weekday = weekday(now, calendar: calendar)
        var soonestOpen: (until: Int, start: Int, warned: Bool, budget: Int?, warnedAt: Date?)?
        var soonest: (date: Date, until: Date?, names: [String], budget: Int?, exhausted: Bool)?
        var unnamedAllDay: [String] = []
        var unnamedOpen: [String] = []
        var unnamedNext: [String] = []

        for target in config.targets {
            switch statuses[target.id] ?? .blockedAllDay {
            case .anchored:
                summary.blockedCount += 1
            case .unconfigured:
                summary.unconfiguredCount += 1
            case .blockedAllDay:
                summary.blockedCount += 1
            case .open(let until):
                let day = dayKey(now, calendar: calendar)
                let warned = state.runtime.wasWarned(target.id, dayKey: day)
                if target.rule?.isAllDay ?? false {
                    if target.isNamed { summary.allDayNames.append(target.displayName) }
                    else { unnamedAllDay.append(target.displayName) }
                    summary.allDayWarned = summary.allDayWarned || warned
                } else {
                    if target.isNamed { summary.openNames.append(target.displayName) }
                    else { unnamedOpen.append(target.displayName) }
                    if soonestOpen == nil || until < soonestOpen!.until {
                        let start = target.rule?.window(containing: minute, on: weekday)?.startMinute ?? 0
                        soonestOpen = (
                            until,
                            start,
                            warned,
                            target.rule?.limit(on: weekday),
                            state.runtime.warnedMoment(target.id, dayKey: day)
                        )
                    }
                }
            case .exhausted(let next):
                summary.exhaustedCount += 1
                summary.blockedCount += 1
                if let next { consider(next, target, exhausted: true) }
            case .closed(let next):
                summary.blockedCount += 1
                consider(next, target, exhausted: false)
            }
        }
        func consider(_ next: NextOpen, _ target: Target, exhausted: Bool) {
            let date = date(at: next, from: now, calendar: calendar)
            let name = target.displayName
            let budget = target.rule?.limit(on: Policy.weekday(date, calendar: calendar))
            let until = close(of: next, in: target, from: now, calendar: calendar)
            if let current = soonest {
                if date < current.date {
                    soonest = (date, until, [], budget, exhausted)
                    unnamedNext = []
                } else if date != current.date {
                    return
                } else if let until, current.until.map({ until < $0 }) ?? true {
                    soonest?.until = until
                }
            } else {
                soonest = (date, until, [], budget, exhausted)
            }
            if target.isNamed { soonest?.names.append(name) } else { unnamedNext.append(name) }
        }
        if let soonestOpen {
            summary.openUntil = date(atMinute: soonestOpen.until, of: now, calendar: calendar)
            summary.openStart = date(atMinute: soonestOpen.start, of: now, calendar: calendar)
            summary.openWarned = soonestOpen.warned
            summary.openBudgetMinutes = soonestOpen.budget
            summary.openWarnedAt = soonestOpen.warnedAt
        }
        summary.allDayNames += unnamedAllDay
        summary.openNames += unnamedOpen
        summary.nextOpenAt = soonest?.date
        summary.nextOpenUntil = soonest?.until
        summary.nextOpenNames = (soonest?.names ?? []) + unnamedNext
        summary.nextOpenBudgetMinutes = soonest?.budget
        summary.nextOpenIsExhausted = soonest?.exhausted ?? false
        return summary
    }
}
