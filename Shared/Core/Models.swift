import Foundation
#if os(iOS) && !NO_SCREEN_TIME
import ManagedSettings
#endif

struct Weekdays: OptionSet, Hashable {
    let rawValue: UInt8

    init(rawValue: UInt8) { self.rawValue = rawValue & 0x7F }

    init(weekday: Int) {
        self.init(rawValue: (1...7).contains(weekday) ? 1 << UInt8(weekday - 1) : 0)
    }

    static let sunday = Weekdays(weekday: 1)
    static let monday = Weekdays(weekday: 2)
    static let tuesday = Weekdays(weekday: 3)
    static let wednesday = Weekdays(weekday: 4)
    static let thursday = Weekdays(weekday: 5)
    static let friday = Weekdays(weekday: 6)
    static let saturday = Weekdays(weekday: 7)
    static let all = Weekdays(rawValue: 0x7F)
    static let weekdays: Weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
    static let weekend: Weekdays = [.saturday, .sunday]

    var count: Int { rawValue.nonzeroBitCount }
    func contains(weekday: Int) -> Bool { contains(Weekdays(weekday: weekday)) }
    mutating func toggle(weekday: Int) { formSymmetricDifference(Weekdays(weekday: weekday)) }

    func shifted(by days: Int) -> Weekdays {
        let step = ((days % 7) + 7) % 7
        let bits = Int(rawValue)
        return Weekdays(rawValue: UInt8((bits << step | bits >> (7 - step)) & 0x7F))
    }

    static func ordered(calendar: Calendar = .current) -> [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    func firstPosition(calendar: Calendar = .current) -> Int {
        Weekdays.ordered(calendar: calendar).firstIndex { contains(weekday: $0) } ?? 7
    }

    func groupOrder(calendar: Calendar = .current) -> (Int, Int, UInt8) {
        (firstPosition(calendar: calendar), -count, rawValue)
    }
}

extension Weekdays: Codable {
    init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(UInt8.self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct TimeWindow: Codable, Hashable, Identifiable, Comparable {
    var startMinute: Int
    var endMinute: Int
    var days: Weekdays = .all

    var id: String { "\(startMinute)-\(endMinute)-\(days.rawValue)" }
    var durationMinutes: Int { endMinute - startMinute }

    var isValid: Bool {
        startMinute >= 0
            && endMinute <= Furlough.minutesPerDay
            && durationMinutes >= Furlough.minimumWindowMinutes
    }

    var isNight: Bool { endMinute < startMinute }

    var spanMinutes: Int {
        isNight ? Furlough.minutesPerDay - startMinute + endMinute : durationMinutes
    }

    var isValidDraft: Bool {
        let parts = split
        return !parts.isEmpty && parts.allSatisfy(\.isValid)
    }

    var split: [TimeWindow] {
        guard isNight else { return [self] }
        var parts = [TimeWindow(startMinute: startMinute, endMinute: Furlough.minutesPerDay, days: days)]
        if endMinute > 0 {
            parts.append(TimeWindow(startMinute: 0, endMinute: endMinute, days: days.shifted(by: 1)))
        }
        return parts
    }

    private var isEveningHalf: Bool { startMinute > 0 && endMinute == Furlough.minutesPerDay }
    private var isMorningHalf: Bool { startMinute == 0 && endMinute < Furlough.minutesPerDay }

    static func folded(_ windows: [TimeWindow]) -> [TimeWindow] {
        let sorted = windows.sorted()
        var mornings = sorted.filter(\.isMorningHalf)
        var result: [TimeWindow] = []
        for window in sorted where !window.isMorningHalf {
            guard window.isEveningHalf,
                  let index = mornings.firstIndex(where: { $0.days == window.days.shifted(by: 1) })
            else {
                result.append(window)
                continue
            }
            let morning = mornings.remove(at: index)
            result.append(TimeWindow(startMinute: window.startMinute, endMinute: morning.endMinute, days: window.days))
        }
        return result + mornings
    }

    var span: TimeWindow { TimeWindow(startMinute: startMinute, endMinute: endMinute) }

    func applies(on weekday: Int) -> Bool { days.contains(weekday: weekday) }

    func contains(minuteOfDay minute: Int) -> Bool {
        minute >= startMinute && minute < endMinute
    }

    func overlaps(_ other: TimeWindow) -> Bool {
        startMinute < other.endMinute && other.startMinute < endMinute
    }

    func collides(with other: TimeWindow) -> Bool {
        overlaps(other) && !days.isDisjoint(with: other.days)
    }

    static func < (lhs: TimeWindow, rhs: TimeWindow) -> Bool {
        (lhs.startMinute, lhs.endMinute, lhs.days.rawValue) < (rhs.startMinute, rhs.endMinute, rhs.days.rawValue)
    }

    static func grouped(_ windows: [TimeWindow], calendar: Calendar = .current) -> [TimeWindow] {
        windows.sorted { a, b in
            let (ga, gb) = (a.days.groupOrder(calendar: calendar), b.days.groupOrder(calendar: calendar))
            return ga != gb ? ga < gb : (a.startMinute, a.endMinute) < (b.startMinute, b.endMinute)
        }
    }

    static func nextFree(after windows: [TimeWindow], on days: Weekdays) -> TimeWindow? {
        let related = windows.filter { !$0.days.isDisjoint(with: days) }
        var taken = [Bool](repeating: false, count: Furlough.minutesPerDay)
        for window in related {
            let lower = max(0, window.startMinute)
            let upper = min(Furlough.minutesPerDay, window.endMinute)
            guard lower < upper else { continue }
            for minute in lower..<upper { taken[minute] = true }
        }
        let latestEnd = related.map(\.endMinute).max() ?? 12 * 60
        for origin in [min(latestEnd, Furlough.minutesPerDay), 0] {
            var minute = origin
            while minute < Furlough.minutesPerDay {
                guard !taken[minute] else { minute += 1; continue }
                let start = minute
                var end = start
                while end < Furlough.minutesPerDay, !taken[end], end - start < 60 { end += 1 }
                if end - start >= Furlough.minimumWindowMinutes {
                    return TimeWindow(startMinute: start, endMinute: end, days: days)
                }
                minute = end
            }
        }
        return nil
    }

    static func joined(_ windows: [TimeWindow]) -> [TimeWindow] {
        var result: [TimeWindow] = []
        for window in windows.sorted() {
            if let index = result.lastIndex(where: { $0.days == window.days }),
               window.startMinute <= result[index].endMinute {
                result[index].endMinute = max(result[index].endMinute, window.endMinute)
            } else {
                result.append(window)
            }
        }
        return result
    }
}

extension TimeWindow {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startMinute = try container.decode(Int.self, forKey: .startMinute)
        endMinute = try container.decode(Int.self, forKey: .endMinute)
        days = try container.decodeIfPresent(Weekdays.self, forKey: .days) ?? .all
    }
}

struct Rule: Codable, Hashable {
    var windows: [TimeWindow] = []
    var dailyBudgetMinutes: Int = Furlough.defaultBudgetMinutes
    var budgetByWeekday: [Int]?

    static let allDay = TimeWindow(startMinute: 0, endMinute: Furlough.minutesPerDay)

    static let unrestricted = Rule(windows: [], dailyBudgetMinutes: Furlough.minutesPerDay)
    static let alwaysBlocked = Rule(windows: [], dailyBudgetMinutes: 0)

    var isAllDay: Bool { windows.isEmpty }
    var isEverAllowed: Bool { (1...7).contains { isEverAllowed(on: $0) } }
    func limit(on weekday: Int) -> Int? {
        let minutes = budget(on: weekday)
        return minutes < Furlough.minutesPerDay ? minutes : nil
    }
    var sortedWindows: [TimeWindow] { windows.sorted() }
    var isSameEveryDay: Bool { windows.allSatisfy { $0.days == .all } }

    // MARK: The budget, day by day

    func budget(on weekday: Int) -> Int {
        guard let byWeekday = budgetByWeekday, byWeekday.count == 7, (1...7).contains(weekday) else {
            return dailyBudgetMinutes
        }
        return byWeekday[weekday - 1]
    }

    var isSameBudgetEveryDay: Bool {
        guard let byWeekday = budgetByWeekday, byWeekday.count == 7 else { return true }
        return byWeekday.allSatisfy { $0 == byWeekday[0] }
    }

    var normalized: Rule {
        guard !isSameBudgetEveryDay else {
            var copy = self
            copy.dailyBudgetMinutes = budget(on: 1)
            copy.budgetByWeekday = nil
            return copy
        }
        return self
    }

    var representativeBudget: Int {
        guard budgetByWeekday != nil else { return dailyBudgetMinutes }
        var counts: [Int: Int] = [:]
        for weekday in 1...7 { counts[budget(on: weekday), default: 0] += 1 }
        return counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? dailyBudgetMinutes
    }

    func effectiveBudget(on weekday: Int) -> Int {
        isEverAllowed(on: weekday) ? budget(on: weekday) : 0
    }

    func isEverAllowed(on weekday: Int) -> Bool {
        guard budget(on: weekday) > 0 else { return false }
        return isAllDay || windows.contains { $0.applies(on: weekday) }
    }

    func isEquivalent(to other: Rule) -> Bool {
        (1...7).allSatisfy { budget(on: $0) == other.budget(on: $0) } && sortedWindows == other.sortedWindows
    }

    func windows(on weekday: Int) -> [TimeWindow] {
        guard budget(on: weekday) > 0 else { return [] }
        return isAllDay ? [Self.allDay] : sortedWindows.filter { $0.applies(on: weekday) }
    }

    func allowedMask(on weekday: Int) -> [Bool] {
        var mask = [Bool](repeating: false, count: Furlough.minutesPerDay)
        guard isEverAllowed(on: weekday) else { return mask }
        for window in windows(on: weekday) {
            let lower = max(0, window.startMinute)
            let upper = min(Furlough.minutesPerDay, window.endMinute)
            guard lower < upper else { continue }
            for minute in lower..<upper { mask[minute] = true }
        }
        return mask
    }

    func continuation(after weekday: Int) -> TimeWindow? {
        guard !isAllDay else { return nil }
        return windows(on: weekday % 7 + 1).first { $0.startMinute == 0 && $0.endMinute < Furlough.minutesPerDay }
    }

    func continues(into weekday: Int) -> TimeWindow? {
        guard !isAllDay,
              windows(on: weekday).contains(where: { $0.startMinute == 0 && $0.endMinute < Furlough.minutesPerDay })
        else { return nil }
        return windows(on: weekday == 1 ? 7 : weekday - 1)
            .first { $0.startMinute > 0 && $0.endMinute == Furlough.minutesPerDay }
    }

    func window(containing minute: Int, on weekday: Int) -> TimeWindow? {
        guard isEverAllowed(on: weekday) else { return nil }
        return windows(on: weekday).first { $0.contains(minuteOfDay: minute) }
    }

    func isTighterOrEqual(to other: Rule) -> Bool {
        for weekday in 1...7 {
            let mine = allowedMask(on: weekday)
            let theirs = other.allowedMask(on: weekday)
            for minute in 0..<Furlough.minutesPerDay where mine[minute] && !theirs[minute] {
                return false
            }
            if effectiveBudget(on: weekday) > other.effectiveBudget(on: weekday) { return false }
        }
        return true
    }

    var validationError: String? {
        for window in windows where !window.isValid {
            return "Each window must be at least \(Furlough.minimumWindowMinutes) minutes long, and a night that runs past midnight needs that much on each side of it."
        }
        if windows.contains(where: { $0.days.isEmpty }) {
            return "Each window needs at least one day."
        }
        let sorted = sortedWindows
        for (index, a) in sorted.enumerated() {
            for b in sorted[(index + 1)...] where a.collides(with: b) {
                return "Windows on the same day must not overlap."
            }
        }
        return nil
    }
}

extension Rule {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windows = try container.decodeIfPresent([TimeWindow].self, forKey: .windows) ?? []
        dailyBudgetMinutes = try container.decode(Int.self, forKey: .dailyBudgetMinutes)
        let byWeekday = try? container.decodeIfPresent([Int].self, forKey: .budgetByWeekday)
        budgetByWeekday = (byWeekday?.count == 7) ? byWeekday : nil
    }
}

enum TargetKind: Codable, Hashable {
    #if os(iOS)
    case application(ApplicationToken)
    case webDomain(WebDomainToken)
    case category(ActivityCategoryToken)
    case host(String)
    #else
    case macApp(bundleID: String)
    case host(String)
    #endif

    var isCategory: Bool {
        #if os(iOS)
        if case .category = self { return true }
        #endif
        return false
    }

    var isApplication: Bool {
        #if os(iOS)
        if case .application = self { return true }
        #else
        if case .macApp = self { return true }
        #endif
        return false
    }
}

/// The rule an edit replaced, so a change is takeable-back for `Furlough.undoWindowMinutes`.
/// Always the exact prior rule, never a looser one — this is what stops undo from being usable
/// as a way to loosen something that was already open.
struct RuleUndo: Codable, Hashable {
    var rule: Rule?
    /// Furlough's own time when the edit landed, never the device's — `SharedState.now`.
    var savedAt: Date

    var expiresAt: Date {
        savedAt.addingTimeInterval(TimeInterval(Furlough.undoWindowMinutes) * 60)
    }

    func isOpen(at now: Date) -> Bool { now < expiresAt }
}

struct Target: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: TargetKind
    var also: [TargetKind]?
    var nickname = ""
    var rule: Rule?
    var addedAt = Date.now
    var systemName: String?
    var undo: RuleUndo?
    var utilityLevel: Utility?

    var kinds: [TargetKind] { [kind] + (also ?? []) }

    var isLinked: Bool { !(also ?? []).isEmpty }

    func covers(_ kind: TargetKind) -> Bool { kinds.contains(kind) }

    var utility: Utility { utilityLevel ?? .unset }
    var hasChosenUtility: Bool { utilityLevel != nil }

    var defaultName: String {
        if let systemName, !systemName.isEmpty { return systemName }
        return switch kind {
        #if os(iOS)
        case .application: "This app"
        case .webDomain: "This website"
        case .category: "This category"
        case .host(let host): host
        #else
        case .macApp(let bundleID): bundleID
        case .host(let host): host
        #endif
        }
    }

    var displayName: String { nickname.isEmpty ? defaultName : nickname }

    var isNamed: Bool {
        if !nickname.isEmpty { return true }
        if let systemName, !systemName.isEmpty { return true }
        #if os(iOS)
        if case .host = kind { return true }
        return false
        #else
        return true
        #endif
    }
}

struct PairedTag: Codable, Equatable, Identifiable {
    var id: Data
    var name: String

    static let maxNameLength = 24
}

struct AnchorProfile: Codable, Equatable {
    enum Scope: String, Codable, CaseIterable, Sendable {
        case chosen
        case everythingExcept
    }

    var scope: Scope = .chosen
    var kinds: [TargetKind] = []
    var isAnchored = false
    var anchoredAt: Date?
    var until: Date?
    var schedules: [AnchorSchedule] = []
    /// Increments on every drop/release on either device; the clock `AnchorSync.merge` orders by.
    var sequence: Int = 0
    var tags: [PairedTag] = []

    var isPaired: Bool { !tags.isEmpty }
    var canPairMore: Bool { tags.count < Furlough.maxAnchorTags }
    var count: Int { kinds.count }
    var anchorsEverything: Bool { scope == .everythingExcept }
    var hasSomethingToHold: Bool { anchorsEverything || !kinds.isEmpty }
    var canAnchor: Bool { hasSomethingToHold && isPaired && !isAnchored }
    func contains(_ kind: TargetKind) -> Bool { kinds.contains(kind) }
    func holds(_ kind: TargetKind) -> Bool {
        switch scope {
        case .chosen: contains(kind)
        case .everythingExcept: !contains(kind)
        }
    }
    var heldDescription: String {
        switch scope {
        case .chosen: "\(kinds.count) \(kinds.count == 1 ? "item" : "items")"
        case .everythingExcept: kinds.isEmpty ? "Everything" : "Everything except \(kinds.count)"
        }
    }
    var blockedDescription: String {
        let noun = kinds.allSatisfy(\.isApplication) ? "application" : "item"
        return "\(kinds.count) \(noun)\(kinds.count == 1 ? "" : "s") blocked"
    }
    func tag(matching scanned: Data) -> PairedTag? { tags.first { $0.id == scanned } }
    var nextTagName: String {
        var n = tags.count + 1
        while tags.contains(where: { $0.name == "Tag \(n)" }) { n += 1 }
        return "Tag \(n)"
    }
}

extension AnchorProfile {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        scope = try container.decodeIfPresent(Scope.self, forKey: .scope) ?? .chosen
        kinds = try container.decodeIfPresent([TargetKind].self, forKey: .kinds) ?? []
        isAnchored = try container.decodeIfPresent(Bool.self, forKey: .isAnchored)
            ?? legacy.decodeIfPresent(Bool.self, forKey: .isBricked) ?? false
        anchoredAt = try container.decodeIfPresent(Date.self, forKey: .anchoredAt)
            ?? legacy.decodeIfPresent(Date.self, forKey: .brickedAt)
        until = try container.decodeIfPresent(Date.self, forKey: .until)
        schedules = try container.decodeIfPresent([AnchorSchedule].self, forKey: .schedules) ?? []
        sequence = try container.decodeIfPresent(Int.self, forKey: .sequence) ?? 0
        if let stored = try container.decodeIfPresent([PairedTag].self, forKey: .tags) {
            tags = Array(stored.prefix(Furlough.maxAnchorTags))
        } else if let single = try legacy.decodeIfPresent(Data.self, forKey: .tagID) {
            tags = [PairedTag(id: single, name: "Tag 1")]
        }
    }

    private enum LegacyKeys: String, CodingKey { case isBricked, brickedAt, tagID }
}

struct Config: Codable, Equatable {
    var targets: [Target] = []
    var loosenDelayHours: Int = Furlough.defaultLoosenDelayHours
    var anchor = AnchorProfile()
    /// Set once, the first time Screen Time access is granted, and never moved after — this is
    /// also the record that the install already had its trial, so toggling access off/on can't
    /// grant a fresh one.
    var trialStartedAt: Date?
    var trialEndsAt: Date?
    var isInTrial = false
    var link = LinkPreferences()
    var schemaVersion = 1

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        targets = try container.decode([Target].self, forKey: .targets)
        loosenDelayHours = try container.decode(Int.self, forKey: .loosenDelayHours)
        anchor = try container.decodeIfPresent(AnchorProfile.self, forKey: .anchor)
            ?? legacy.decodeIfPresent(AnchorProfile.self, forKey: .brick)
            ?? AnchorProfile()
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        trialStartedAt = try container.decodeIfPresent(Date.self, forKey: .trialStartedAt)
        trialEndsAt = try container.decodeIfPresent(Date.self, forKey: .trialEndsAt)
        isInTrial = try container.decodeIfPresent(Bool.self, forKey: .isInTrial) ?? false
        link = try container.decodeIfPresent(LinkPreferences.self, forKey: .link) ?? LinkPreferences()
    }

    private enum LegacyKeys: String, CodingKey { case brick }

    var loosenDelay: TimeInterval { TimeInterval(loosenDelayHours) * 3600 }

    func isAnchored(_ target: Target, at now: Date) -> Bool { target.kinds.contains { anchor.blocks($0, at: now) } }

    func target(id: UUID) -> Target? { targets.first { $0.id == id } }
    func target(kind: TargetKind) -> Target? { targets.first { $0.covers(kind) } }
}

enum PendingKind: Codable, Hashable {
    case setRule(targetID: UUID, rule: Rule)
    case removeTarget(targetID: UUID)
    case setDelay(hours: Int)
    case setUtility(targetID: UUID, level: Utility)
    case unlink(targetID: UUID, kind: TargetKind)
    case setAnchorSchedules([AnchorSchedule])
}

struct PendingChange: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: PendingKind
    var createdAt = Date.now
    var effectiveAt: Date

    var targetID: UUID? {
        switch kind {
        case .setRule(let id, _), .removeTarget(let id), .setUtility(let id, _), .unlink(let id, _): id
        case .setDelay, .setAnchorSchedules: nil
        }
    }
}

struct RuntimeState: Codable, Equatable {
    var exhausted: [String: String] = [:]
    var warned: [String: String] = [:]
    /// When each warning fired. Screen Time only ever reports "~5 minutes left" or "spent", so
    /// this warning moment is the only real deadline the Live Activity can count down to.
    var warnedAt: [String: Date] = [:]
    var clock: ClockMark?
    var zone: ZoneMark?
    var lastReconcile: Date?
    var lastRegistration: Date?
    var registrationError: String?
    /// The record, keyed by `Policy.dayKey`; written only through `Record`, never read by `Policy.decide`.
    var days: [String: DayRecord] = [:]
    var recordedThrough: Date?

    init() {}

    func isExhausted(_ id: UUID, dayKey: String) -> Bool { exhausted[id.uuidString] == dayKey }
    func wasWarned(_ id: UUID, dayKey: String) -> Bool { warned[id.uuidString] == dayKey }
    func warnedMoment(_ id: UUID, dayKey: String) -> Date? {
        guard wasWarned(id, dayKey: dayKey) else { return nil }
        return warnedAt[id.uuidString]
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exhausted = try container.decodeIfPresent([String: String].self, forKey: .exhausted) ?? [:]
        warned = try container.decodeIfPresent([String: String].self, forKey: .warned) ?? [:]
        warnedAt = try container.decodeIfPresent([String: Date].self, forKey: .warnedAt) ?? [:]
        clock = try container.decodeIfPresent(ClockMark.self, forKey: .clock)
        zone = try container.decodeIfPresent(ZoneMark.self, forKey: .zone)
        lastReconcile = try container.decodeIfPresent(Date.self, forKey: .lastReconcile)
        lastRegistration = try container.decodeIfPresent(Date.self, forKey: .lastRegistration)
        registrationError = try container.decodeIfPresent(String.self, forKey: .registrationError)
        days = try container.decodeIfPresent([String: DayRecord].self, forKey: .days) ?? [:]
        recordedThrough = try container.decodeIfPresent(Date.self, forKey: .recordedThrough)
    }
}

struct DayRecord: Codable, Equatable {
    var targets: [String: TargetDay] = [:]
    var queued = 0
    var cancelled = 0
    var landed = 0
    var longestAnchorMinutes = 0

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        targets = try container.decodeIfPresent([String: TargetDay].self, forKey: .targets) ?? [:]
        queued = try container.decodeIfPresent(Int.self, forKey: .queued) ?? 0
        cancelled = try container.decodeIfPresent(Int.self, forKey: .cancelled) ?? 0
        landed = try container.decodeIfPresent(Int.self, forKey: .landed) ?? 0
        longestAnchorMinutes = try container.decodeIfPresent(Int.self, forKey: .longestAnchorMinutes) ?? 0
    }
}

/// What one target did on one day. Minutes are minutes of the *day* (shielded/open), not usage —
/// the phone can't see actual use without the Screen Time data-access entitlement.
struct TargetDay: Codable, Equatable {
    var spent = false
    var warned = false
    var openMinutes = 0
    var shieldedMinutes = 0
    var anchoredMinutes = 0

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spent = try container.decodeIfPresent(Bool.self, forKey: .spent) ?? false
        warned = try container.decodeIfPresent(Bool.self, forKey: .warned) ?? false
        openMinutes = try container.decodeIfPresent(Int.self, forKey: .openMinutes) ?? 0
        shieldedMinutes = try container.decodeIfPresent(Int.self, forKey: .shieldedMinutes) ?? 0
        anchoredMinutes = try container.decodeIfPresent(Int.self, forKey: .anchoredMinutes) ?? 0
    }
}

struct SharedState: Codable, Equatable {
    var config = Config()
    var pending: [PendingChange] = []
    var runtime = RuntimeState()
}

// MARK: - Host lookups

extension Config {
    func target(host: String) -> Target? {
        let host = host.lowercased()
        return targets
            .compactMap { target -> (Target, Int)? in
                guard let matched = target.hosts.filter({ Hosts.matches(host, rule: $0) }).max(by: { $0.count < $1.count })
                else { return nil }
                return (target, matched.count)
            }
            .max { a, b in a.1 < b.1 }?
            .0
    }
}

extension TargetKind {
    var isHost: Bool {
        if case .host = self { return true }
        return false
    }

    var hostName: String? {
        if case .host(let h) = self { return h }
        return nil
    }
}

extension Target {
    var host: String { kind.hostName ?? "" }

    var hosts: [String] { kinds.compactMap(\.hostName) }

    var hasHost: Bool { kinds.contains(where: \.isHost) }

    var coversApp: Bool {
        kinds.contains { kind in
            #if os(iOS)
            if case .application = kind { return true }
            #else
            if case .macApp = kind { return true }
            #endif
            return false
        }
    }

    var isCounted: Bool { kinds.contains { !$0.isHost } }

    var uncountedHosts: [String] { isCounted ? hosts : [] }

    var coversSite: Bool {
        kinds.contains { kind in
            #if os(iOS)
            if case .webDomain = kind { return true }
            #endif
            return kind.isHost
        }
    }
}

#if !os(iOS)
// MARK: - Mac lookups

extension Config {
    func target(bundleID: String) -> Target? {
        targets.first { $0.kind == .macApp(bundleID: bundleID) }
    }
}

extension Target {
    var bundleID: String? {
        if case .macApp(let id) = kind { return id }
        return nil
    }
}
#endif
