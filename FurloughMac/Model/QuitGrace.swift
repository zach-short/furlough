import Foundation

struct QuitGrace {
    static let full: TimeInterval = 45
    static let brief: TimeInterval = 2
    static let settled: TimeInterval = 60

    static func duration(age: TimeInterval) -> TimeInterval {
        age >= settled ? full : brief
    }

    enum Step: Equatable {
        case ask(deadline: Date)
        case wait(deadline: Date)
        case force(first: Bool)
    }

    private var deadlines: [pid_t: Date] = [:]
    private var forced: Set<pid_t> = []

    func deadline(for pid: pid_t) -> Date? { deadlines[pid] }

    mutating func step(pid: pid_t, age: TimeInterval, now: Date) -> Step {
        guard let deadline = deadlines[pid] else {
            let deadline = now.addingTimeInterval(Self.duration(age: age))
            deadlines[pid] = deadline
            return .ask(deadline: deadline)
        }
        guard now >= deadline else { return .wait(deadline: deadline) }
        return .force(first: forced.insert(pid).inserted)
    }

    mutating func forget(except alive: Set<pid_t>) {
        deadlines = deadlines.filter { alive.contains($0.key) }
        forced = forced.intersection(alive)
    }

    #if DEBUG || TESTING_TOOLS
    mutating func forgetAll() {
        deadlines = [:]
        forced = []
    }
    #endif
}
