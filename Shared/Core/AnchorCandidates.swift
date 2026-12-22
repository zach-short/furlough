import Foundation

extension Config {
    var anchorCandidates: [Target] {
        targets.filter { target in
            target.rule != nil && !target.kinds.allSatisfy(anchor.contains)
        }
    }
}

extension AnchorProfile {
    @discardableResult
    mutating func add(_ targets: [Target]) -> Bool {
        var added = false
        for kind in targets.flatMap(\.kinds) where !contains(kind) {
            kinds.append(kind)
            added = true
        }
        return added
    }

    /// Mirror of `add`: a linked target comes off as one thing too. Caller checks the lock.
    @discardableResult
    mutating func remove(_ targets: [Target]) -> Bool {
        let going = Set(targets.flatMap(\.kinds))
        guard kinds.contains(where: going.contains) else { return false }
        kinds.removeAll(where: going.contains)
        return true
    }

    func lists(_ target: Target) -> Bool { target.kinds.allSatisfy(contains) }

    func willHold(_ target: Target) -> Bool { target.kinds.contains { holds($0) } }
}

extension Config {
    var essentialKinds: [TargetKind] {
        targets.filter { $0.utilityLevel == .essential }.flatMap(\.kinds)
    }
}
