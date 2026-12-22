import Foundation

struct Diagnostics: Equatable, Sendable {
    enum Level: Equatable, Sendable {
        case well
        case warn
        case bad
    }

    var line: String
    var level: Level

    var isWell: Bool { level == .well }

    struct Reading: Equatable, Sendable {
        var screenTimeAllowed: Bool
        var appGroupAvailable: Bool
        var notificationsAllowed: Bool?
        var registrationError: String?

        init(
            screenTimeAllowed: Bool,
            appGroupAvailable: Bool,
            notificationsAllowed: Bool?,
            registrationError: String? = nil
        ) {
            self.screenTimeAllowed = screenTimeAllowed
            self.appGroupAvailable = appGroupAvailable
            self.notificationsAllowed = notificationsAllowed
            self.registrationError = registrationError
        }
    }

    static func summary(_ reading: Reading) -> Diagnostics {
        if !reading.screenTimeAllowed {
            return Diagnostics(line: "Screen Time access is off", level: .bad)
        }
        if !reading.appGroupAvailable {
            return Diagnostics(line: "The App Group is missing", level: .bad)
        }
        if reading.registrationError != nil {
            return Diagnostics(line: "A schedule did not register", level: .bad)
        }
        if reading.notificationsAllowed != true {
            return Diagnostics(line: "Notifications are off", level: .warn)
        }
        return Diagnostics(line: "All good", level: .well)
    }

    static let detail = "Screen Time, notifications, shields"

    // MARK: The Mac

    struct MacReading: Equatable, Sendable {
        enum Filter: Equatable, Sendable {
            case notInstalled
            case waiting
            case on
            case broken
        }

        var filter: Filter
        var refusedBrowser: String?
        var appGroupAvailable: Bool
        var notificationsAllowed: Bool?

        init(
            filter: Filter,
            refusedBrowser: String? = nil,
            appGroupAvailable: Bool,
            notificationsAllowed: Bool?
        ) {
            self.filter = filter
            self.refusedBrowser = refusedBrowser
            self.appGroupAvailable = appGroupAvailable
            self.notificationsAllowed = notificationsAllowed
        }
    }

    static func macSummary(_ reading: MacReading) -> Diagnostics {
        if reading.filter == .broken {
            return Diagnostics(line: "The web filter is switched off", level: .bad)
        }
        if let browser = reading.refusedBrowser {
            return Diagnostics(line: "Furlough cannot read \(browser)", level: .bad)
        }
        if !reading.appGroupAvailable {
            return Diagnostics(line: "The App Group is missing", level: .bad)
        }
        if reading.filter == .waiting {
            return Diagnostics(line: "The web filter is waiting on System Settings", level: .warn)
        }
        if reading.notificationsAllowed != true {
            return Diagnostics(line: "Notifications are off", level: .warn)
        }
        if reading.filter == .notInstalled {
            return Diagnostics(line: "The web filter is not installed", level: .warn)
        }
        return Diagnostics(line: "All good", level: .well)
    }

    static let macDetail = "The web filter, browsers, notifications"
}
