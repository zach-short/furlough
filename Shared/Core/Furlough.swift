import Foundation

enum Furlough {
    static let appGroupID = "group.com.zachshort.furlough"
    /// Starts with the team identifier rather than "group." — on the Mac that needs no
    /// provisioning profile, so no registered Mac: the signing team is the proof.
    static let macAppGroupID = "X9V4L6HR2R.com.zachshort.furlough"
    static let storeName = "furlough"
    static let bundleID = "com.zachshort.furlough"
    static let anchorControlKind = "com.zachshort.furlough.dropAnchor"
    static let anchorNotificationCategory = "com.zachshort.furlough.notification.moment"
    static let anchorNotificationAction = "com.zachshort.furlough.notification.dropAnchor"
    static let minutesPerDay = 1440
    static let minimumWindowMinutes = 15
    /// DeviceActivity rejects more than 20 concurrently monitored activities.
    static let maxActivities = 20
    static let warningMinutes = 5
    static let defaultLoosenDelayHours = 24
    static let minimumLoosenDelayHours = 1
    static let defaultBudgetMinutes = 30
    /// Covers a first whole week including a weekend, when window rules first get exercised.
    /// Fixed the moment access is granted, never extended.
    static let trialDays = 7
    static let trialDelayHours = 1
    static let undoWindowMinutes = 15
    static let digestWeekday = 2
    static let digestHour = 9
    static let maxAnchorTags = 3
}
