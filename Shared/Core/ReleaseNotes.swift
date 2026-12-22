import Foundation

/// What changed in each version. Notes are data, not code: `release-notes.json` at the repo
/// root is the one copy, bundled into both apps and imported by the site — a second copy would
/// drift. Versioning rules live in README.md; `ReleaseNotesTests` holds the file to them.
enum ReleaseNotes {
    private static let resource = "release-notes"

    // MARK: - The shapes the file decodes into

    struct Release: Codable, Identifiable, Sendable {
        let version: String
        let date: String
        let channel: Channel
        let headline: String
        let lead: String
        let changes: [Change]

        var id: String { version }

        var number: Version { Version(version) }

        var day: Date? { Self.formatter.date(from: date) }

        var dayLabel: String {
            guard let day else { return date }
            return Self.display.string(from: day)
        }

        private static let display: DateFormatter = {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_GB")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "d MMMM yyyy"
            return formatter
        }()

        private static let formatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter
        }()
    }

    struct Change: Codable, Identifiable, Sendable {
        let kind: Kind
        let platform: Platform
        let title: String
        let detail: String

        var id: String { title }
    }

    enum Channel: String, Codable, Sendable {
        case appStore = "appstore"
        case testFlight = "testflight"
        case unreleased

        var label: String {
            switch self {
            case .appStore: "App Store"
            case .testFlight: "TestFlight"
            case .unreleased: "Unreleased"
            }
        }
    }

    enum Kind: String, Codable, Sendable, CaseIterable {
        case new
        case better
        case fixed

        var label: String {
            switch self {
            case .new: "New"
            case .better: "Better"
            case .fixed: "Fixed"
            }
        }
    }

    enum Platform: String, Codable, Sendable {
        case both
        case iphone
        case mac

        static var current: Platform {
            #if os(macOS)
            .mac
            #else
            .iphone
            #endif
        }

        func shows(on platform: Platform) -> Bool { self == .both || self == platform }

        func badge(on platform: Platform) -> String? {
            guard self != .both, self != platform else { return nil }
            return self == .mac ? "Mac" : "iPhone"
        }
    }

    // MARK: - Reading the file

    static var all: [Release] { loaded }

    static func all(on platform: Platform = .current) -> [Release] { filter(loaded, to: platform) }

    static func filter(_ releases: [Release], to platform: Platform) -> [Release] {
        releases.compactMap { release in
            let changes = release.changes.filter { $0.platform.shows(on: platform) }
            guard !changes.isEmpty else { return nil }
            return Release(
                version: release.version,
                date: release.date,
                channel: release.channel,
                headline: release.headline,
                lead: release.lead,
                changes: changes
            )
        }
    }

    static func current(on platform: Platform = .current) -> Release? {
        guard let version = bundleVersion else { return nil }
        return all(on: platform).first { $0.number == version }
    }

    static func bundleRelease() -> Release? {
        guard let version = bundleVersion else { return nil }
        return loaded.first { $0.number == version }
    }

    static func newest(on platform: Platform = .current) -> Release? { all(on: platform).first }

    static var bundleVersion: Version? {
        guard let string = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !string.isEmpty else { return nil }
        return Version(string)
    }

    static func decode(_ data: Data) throws -> [Release] {
        try JSONDecoder().decode(File.self, from: data).versions
    }

    private struct File: Codable {
        let versions: [Release]
    }

    private static let loaded: [Release] = {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json") else {
            SharedStore.log("release notes: no \(resource).json in the bundle")
            return []
        }
        do {
            return try decode(try Data(contentsOf: url))
        } catch {
            SharedStore.log("release notes: \(error)")
            return []
        }
    }()
}

// MARK: - Version

struct Version: Comparable, Hashable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        major = parts.count > 0 ? parts[0] : 0
        minor = parts.count > 1 ? parts[1] : 0
        patch = parts.count > 2 ? parts[2] : 0
    }

    var string: String { "\(major).\(minor).\(patch)" }

    var description: String { string }

    static func < (lhs: Version, rhs: Version) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}
