import Foundation

enum NotificationKind: String, CaseIterable, Codable, Sendable {
    case windowOpened
    case windowClosing
    case budgetWarning
    case budgetSpent
    case anchorDropped
    case anchorLifted
    case looseningWarning
    case looseningLanded
    case weeklyDigest

    var title: String {
        switch self {
        case .windowOpened: "Window opened"
        case .windowClosing: "Window closing"
        case .budgetWarning: "\(Furlough.warningMinutes) minutes left"
        case .budgetSpent: "Time's up"
        case .anchorDropped: "Anchor dropped"
        case .anchorLifted: "Anchor lifted"
        case .looseningWarning: "Loosening lands in an hour"
        case .looseningLanded: "Change landed"
        case .weeklyDigest: "Weekly digest"
        }
    }

    var detail: String {
        switch self {
        case .windowOpened: "When an app or site becomes usable."
        case .windowClosing: "Five minutes before a window shuts."
        case .budgetWarning: "Five minutes of a daily budget left."
        case .budgetSpent: "A budget is spent and the shield is back."
        case .anchorDropped: "The anchor dropped on a schedule, or on another device."
        case .anchorLifted: "A timed anchor's time came and it lifted."
        case .looseningWarning: "An hour before a queued loosening lands — time to cancel it."
        case .looseningLanded: "A queued change has landed."
        case .weeklyDigest: "Monday morning, the week just gone."
        }
    }
}

/// Which notifications this device wants. Kept in the **App Group**, not `Config`: it is this
/// device's own, it must not travel in an exported setup or wait out a loosening delay, and an
/// app extension does not share the app's `UserDefaults.standard` — the monitor reads it to
/// decide whether to post at all.
///
/// Stored as the set that is *off*, so a kind added later is on by default without a migration.
enum NotificationPreferences {
    #if os(iOS)
    static let key = "furlough.notifications.muted"
    static let legacyDigestKey = "furlough.weeklyDigest"
    #else
    static let key = "furlough.mac.notifications.muted"
    static let legacyDigestKey = "furlough.mac.weeklyDigest"
    #endif

    static var muted: Set<NotificationKind> {
        muted(
            stored: SharedStore.defaults.array(forKey: key) as? [String],
            legacyDigest: SharedStore.defaults.object(forKey: legacyDigestKey) as? Bool
        )
    }

    static func muted(stored: [String]?, legacyDigest: Bool?) -> Set<NotificationKind> {
        guard let stored else {
            return legacyDigest == false ? [.weeklyDigest] : []
        }
        return Set(stored.compactMap(NotificationKind.init(rawValue:)))
    }

    static func isOn(_ kind: NotificationKind) -> Bool { !muted.contains(kind) }

    static func set(_ kind: NotificationKind, on: Bool) {
        var off = muted
        if on { off.remove(kind) } else { off.insert(kind) }
        SharedStore.defaults.set(off.map(\.rawValue).sorted(), forKey: key)
        // Kept in step while an older build could still be reading it — a downgrade that lost
        // a digest switch would be a notification arriving after it was told not to.
        if kind == .weeklyDigest { SharedStore.defaults.set(on, forKey: legacyDigestKey) }
    }

    static func forgetAll() {
        SharedStore.defaults.removeObject(forKey: key)
        SharedStore.defaults.removeObject(forKey: legacyDigestKey)
    }
}
