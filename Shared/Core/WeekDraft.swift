import Foundation

struct WeekDraft: Equatable {
    private var spans: [Int: [TimeWindow]] = [:]

    init(windows: [TimeWindow]) {
        for weekday in 1...7 {
            spans[weekday] = TimeWindow.joined(windows.filter { $0.applies(on: weekday) }.map(\.span))
        }
    }

    func spans(on weekday: Int) -> [TimeWindow] { spans[weekday] ?? [] }

    var isAllDay: Bool { spans.values.allSatisfy(\.isEmpty) }

    mutating func set(_ hours: [TimeWindow], on weekday: Int) {
        spans[weekday] = TimeWindow.joined(hours.map(\.span))
    }

    mutating func apply(from source: Int, to days: Weekdays) {
        let hours = spans(on: source)
        for weekday in 1...7 where weekday != source && days.contains(weekday: weekday) {
            spans[weekday] = TimeWindow.joined(spans(on: weekday) + hours)
        }
    }

    var windows: [TimeWindow] {
        var days: [TimeWindow: Weekdays] = [:]
        for weekday in 1...7 {
            for span in spans(on: weekday) {
                days[span, default: []].formUnion(Weekdays(weekday: weekday))
            }
        }
        return days
            .map { TimeWindow(startMinute: $0.key.startMinute, endMinute: $0.key.endMinute, days: $0.value) }
            .sorted()
    }
}

// MARK: Editing a day where it is drawn

extension WeekDraft {
    static let snapMinutes = Furlough.minimumWindowMinutes

    static let addedWindowMinutes = 120

    static func snapped(_ minute: Int) -> Int {
        let step = max(1, snapMinutes)
        let rounded = Int((Double(minute) / Double(step)).rounded()) * step
        return min(Furlough.minutesPerDay, max(0, rounded))
    }

    static func room(in spans: [TimeWindow], at index: Int) -> ClosedRange<Int> {
        guard spans.indices.contains(index) else { return 0...Furlough.minutesPerDay }
        let lower = index > 0 ? spans[index - 1].endMinute : 0
        let upper = index < spans.count - 1 ? spans[index + 1].startMinute : Furlough.minutesPerDay
        return lower...max(lower, upper)
    }

    static func moved(_ spans: [TimeWindow], at index: Int, startingAt minute: Int) -> [TimeWindow] {
        guard spans.indices.contains(index) else { return spans }
        let room = room(in: spans, at: index)
        let length = spans[index].durationMinutes
        let latest = max(room.lowerBound, room.upperBound - length)
        let start = min(max(snapped(minute), room.lowerBound), latest)
        var edited = spans
        edited[index] = TimeWindow(startMinute: start, endMinute: start + length)
        return edited
    }

    static func resized(_ spans: [TimeWindow], at index: Int, startTo minute: Int) -> [TimeWindow] {
        guard spans.indices.contains(index) else { return spans }
        let room = room(in: spans, at: index)
        let end = spans[index].endMinute
        let start = min(max(snapped(minute), room.lowerBound), end - Furlough.minimumWindowMinutes)
        var edited = spans
        edited[index] = TimeWindow(startMinute: start, endMinute: end)
        return edited
    }

    static func resized(_ spans: [TimeWindow], at index: Int, endTo minute: Int) -> [TimeWindow] {
        guard spans.indices.contains(index) else { return spans }
        let room = room(in: spans, at: index)
        let start = spans[index].startMinute
        let end = max(min(snapped(minute), room.upperBound), start + Furlough.minimumWindowMinutes)
        var edited = spans
        edited[index] = TimeWindow(startMinute: start, endMinute: end)
        return edited
    }

    static func added(to spans: [TimeWindow], at minute: Int, length: Int = addedWindowMinutes) -> [TimeWindow]? {
        guard (0..<Furlough.minutesPerDay).contains(minute) else { return nil }
        guard !spans.contains(where: { $0.contains(minuteOfDay: minute) }) else { return nil }
        let lower = spans.filter { $0.endMinute <= minute }.map(\.endMinute).max() ?? 0
        let upper = spans.filter { $0.startMinute > minute }.map(\.startMinute).min() ?? Furlough.minutesPerDay
        guard upper - lower >= Furlough.minimumWindowMinutes else { return nil }
        let span = min(max(length, Furlough.minimumWindowMinutes), upper - lower)
        let start = min(max(snapped(minute - span / 2), lower), upper - span)
        return (spans + [TimeWindow(startMinute: start, endMinute: start + span)]).sorted()
    }

    static func removed(_ spans: [TimeWindow], at index: Int) -> [TimeWindow] {
        guard spans.indices.contains(index) else { return spans }
        var edited = spans
        edited.remove(at: index)
        return edited
    }
}
