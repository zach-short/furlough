import Foundation

func fixedCalendar(firstWeekday: Int = 1) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.firstWeekday = firstWeekday
    return calendar
}

let cal = fixedCalendar()

func plainSpaces(_ text: String) -> String {
    text
        .replacingOccurrences(of: "\u{202F}", with: " ")
        .replacingOccurrences(of: "\u{00A0}", with: " ")
}

func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, calendar: Calendar = cal) -> Date {
    var components = DateComponents()
    components.year = 2026
    components.month = 9
    components.day = day
    components.hour = hour
    components.minute = minute
    return calendar.date(from: components) ?? .distantPast
}

func window(_ start: Int, _ end: Int, _ days: Weekdays = .all) -> TimeWindow {
    TimeWindow(startMinute: start, endMinute: end, days: days)
}

func makeTarget(_ name: String, rule: Rule?, id: UUID = UUID()) -> Target {
    Target(id: id, kind: .host("\(name.lowercased()).com"), nickname: name, rule: rule, addedAt: at(1))
}

func makeConfig(_ targets: [Target], delayHours: Int = 24) -> Config {
    var config = Config()
    config.targets = targets
    config.loosenDelayHours = delayHours
    return config
}

func makeState(_ targets: [Target], pending: [PendingChange] = [], runtime: RuntimeState = RuntimeState()) -> SharedState {
    var state = SharedState()
    state.config = makeConfig(targets)
    state.pending = pending
    state.runtime = runtime
    return state
}
