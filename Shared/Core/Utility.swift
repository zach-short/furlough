import Foundation

enum Utility: Int, Codable, CaseIterable, Sendable {
    case essential = 0
    case useful = 1
    case idle = 2
    case hazard = 3

    static let unset = Utility.useful

    var delayMultiplier: Double {
        switch self {
        case .essential: 0.25
        case .useful: 1
        case .idle: 2
        case .hazard: 4
        }
    }

    var label: String {
        switch self {
        case .essential: "Essential"
        case .useful: "Useful"
        case .idle: "Idle"
        case .hazard: "Hazard"
        }
    }

    var summary: String {
        switch self {
        case .essential: "The phone's own job. Blocking it is the risk."
        case .useful: "Worth having. Nothing breaks if it waits."
        case .idle: "Passes the time."
        case .hazard: "The reason you installed Furlough."
        }
    }

    var warnsBeforeBlocking: Bool { self == .essential || self == .useful }

    var warnsBeforeAnchoring: Bool { warnsBeforeBlocking || self == .idle }
}

extension Config {
    func delayHours(for utility: Utility) -> Int {
        let hours = fullDelayHours(for: utility)
        return isInTrial ? min(hours, Furlough.trialDelayHours) : hours
    }

    func fullDelayHours(for utility: Utility) -> Int {
        let scaled = Double(loosenDelayHours) * utility.delayMultiplier
        return max(Furlough.minimumLoosenDelayHours, Int(scaled.rounded()))
    }

    func fullDelayHours(for target: Target?) -> Int { fullDelayHours(for: target?.utility ?? .unset) }

    func delayHours(for target: Target?) -> Int { delayHours(for: target?.utility ?? .unset) }

    func delay(for target: Target?) -> TimeInterval { TimeInterval(delayHours(for: target)) * 3600 }

    func delayHours(forTargetID id: UUID?) -> Int {
        delayHours(for: id.flatMap { target(id: $0) })
    }

    func delay(forTargetID id: UUID?) -> TimeInterval {
        delay(for: id.flatMap { target(id: $0) })
    }

    var anchorWarning: (utility: Utility, names: [String], detail: String?)? {
        let held = targets
            .filter { target in target.kinds.contains { anchor.holds($0) } && target.utility.warnsBeforeAnchoring }
            .sorted { $0.utility.rawValue < $1.utility.rawValue }
        guard let worst = held.first?.utility else { return nil }
        let named = held.filter { $0.utility == worst }
        let detail = named.compactMap { AppUtility.suggestion(for: $0)?.detail }.first
        var seen = Set<String>()
        let names = named.map(\.displayName).filter { seen.insert($0).inserted }
        return (worst, names, detail)
    }

    var longestDelay: TimeInterval {
        let hours = targets.map { delayHours(for: $0) }.max() ?? delayHours(for: nil)
        return TimeInterval(hours) * 3600
    }
}

enum UtilityText {
    static func blocking(name: String, utility: Utility, detail: String?) -> String? {
        guard utility.warnsBeforeBlocking else { return nil }
        let consequence = detail ?? fallback(name: name, utility: utility)
        switch utility {
        case .essential:
            return "\(consequence) Furlough has no emergency unblock, so undoing this waits out the delay."
        default:
            return consequence
        }
    }

    static func anchoring(names: [String], utility: Utility, detail: String?) -> String? {
        guard utility.warnsBeforeAnchoring else { return nil }
        let plural = names.count > 1
        let consequence = (plural ? nil : detail) ?? fallback(name: list(names), utility: utility, plural: plural)
        switch utility {
        case .essential:
            return "\(consequence) Only the paired tag lifts an anchor. If the tag is not with you, nothing here comes back until you find it."
        default:
            return "\(consequence) Only the paired tag lifts an anchor."
        }
    }

    private static func fallback(name: String, utility: Utility, plural: Bool = false) -> String {
        switch utility {
        case .essential: "\(name) \(plural ? "are" : "is") how this phone does its job."
        case .idle: "\(name) \(plural ? "go" : "goes") the moment you anchor."
        default: "\(name) \(plural ? "are" : "is") worth having around."
        }
    }

    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: "This"
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1])"
        }
    }
}
