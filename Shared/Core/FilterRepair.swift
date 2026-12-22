import Foundation

/// Whether a launch should ask macOS for the web filter again, and why.
///
/// A system extension belongs to the *bundle* that installed it, so replacing
/// `/Applications/Furlough.app` (any update) leaves macOS holding the old bundle's copy —
/// `systemextensionsctl` reports it activated while a properties request from the new bundle
/// comes back empty. Seen on Zach's Mac 2026-09-10 (HANDOFF 35): the app settled on "Not
/// installed" and filtered nothing until someone pressed Install.
///
/// `WebFilter` records which build's extension macOS accepted (version + code hash), so a
/// launch that finds a different one in its own bundle knows it was replaced rather than never
/// installed, whatever the extension service reports.
enum FilterRepair {
    enum Presence: Sendable, Equatable {
        case elsewhere
        case notInstalled
        case installing
        case awaitingApproval
        case disabledInSettings
        case running
        case notFiltering
        case unanswered
        case refused
        case declined
    }

    enum Reason: Sendable, Equatable {
        case neverInstalled
        case replacedByThisBuild
        case serviceStuck
        case attemptRefused

        var sentence: String {
            switch self {
            case .neverInstalled:
                "asked for but not installed; installing again"
            case .replacedByThisBuild:
                "this copy of Furlough is not the one that installed the filter, so macOS is holding the copy the old bundle staged; installing this build's"
            case .serviceStuck:
                "macOS did not answer about the extension, which is what a replaced bundle leaves behind; submitting a fresh activation, which is what clears it"
            case .attemptRefused:
                "the last attempt was refused without anything being asked of you; trying once more for this build"
            }
        }
    }

    enum Action: Sendable, Equatable {
        case leaveAlone
        case activate(Reason)
    }

    static func decide(
        wanted: Bool,
        presence: Presence,
        bundled: String?,
        activated: String?,
        attempted: String?
    ) -> Action {
        guard wanted else { return .leaveAlone }
        switch presence {
        case .elsewhere, .installing, .awaitingApproval:
            return .leaveAlone
        case .disabledInSettings, .declined:
            return .leaveAlone
        case .notInstalled:
            return .activate(bundled != nil && activated != nil && activated != bundled
                ? .replacedByThisBuild
                : .neverInstalled)
        // Running is not necessarily *this* build's copy — an update can land while the old
        // extension keeps enforcing, which macOS reports as healthy.
        case .running, .notFiltering:
            guard let bundled, bundled != activated, attempted != bundled else { return .leaveAlone }
            return .activate(.replacedByThisBuild)
        case .unanswered:
            guard attempted != bundled else { return .leaveAlone }
            return .activate(.serviceStuck)
        case .refused:
            guard attempted != bundled else { return .leaveAlone }
            return .activate(.attemptRefused)
        }
    }
}
