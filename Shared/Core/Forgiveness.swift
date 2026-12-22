import Foundation

enum Forgiveness {
    /// Guarded on `trialStartedAt` rather than `isInTrial` so the record survives the trial
    /// ending — switching Screen Time access off and on is the documented way out of Furlough,
    /// and also the only way back to this call; without the record it would restart weekly.
    @discardableResult
    static func startTrial(_ config: inout Config, now: Date) -> Bool {
        guard config.trialStartedAt == nil else { return false }
        config.trialStartedAt = now
        config.trialEndsAt = now.addingTimeInterval(TimeInterval(Furlough.trialDays) * 86_400)
        config.isInTrial = true
        return true
    }

    /// Ends the week once its date has passed, and forgets undos nobody can reach any more.
    /// True when either happened, so the caller knows to save. `now` is Furlough's own time,
    /// never the device's clock.
    @discardableResult
    static func expire(_ config: inout Config, now: Date) -> Bool {
        var changed = false
        if config.isInTrial, let ends = config.trialEndsAt, now >= ends {
            config.isInTrial = false
            changed = true
        }
        for index in config.targets.indices {
            guard let undo = config.targets[index].undo, !undo.isOpen(at: now) else { continue }
            config.targets[index].undo = nil
            changed = true
        }
        return changed
    }

    static func trialDaysLeft(_ config: Config, at now: Date) -> Int? {
        guard config.isInTrial, let ends = config.trialEndsAt, now < ends else { return nil }
        return max(1, Int((ends.timeIntervalSince(now) / 86_400).rounded(.up)))
    }

    static func record(previous: Rule?, on target: inout Target, at now: Date) {
        target.undo = RuleUndo(rule: previous, savedAt: now)
    }

    static func undo(for target: Target, at now: Date) -> RuleUndo? {
        guard let undo = target.undo, undo.isOpen(at: now) else { return nil }
        return undo
    }

    @discardableResult
    static func revert(targetID: UUID, in state: inout SharedState, now: Date) -> Bool {
        guard let index = state.config.targets.firstIndex(where: { $0.id == targetID }),
              let undo = undo(for: state.config.targets[index], at: now)
        else { return false }
        state.config.targets[index].rule = undo.rule
        state.config.targets[index].undo = nil
        state.pending.removeAll { change in
            if case .setRule(let id, _) = change.kind { return id == targetID }
            return false
        }
        return true
    }
}
