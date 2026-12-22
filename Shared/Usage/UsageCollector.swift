import DeviceActivity
import ManagedSettings
import SwiftUI

/// The app names a `DeviceActivityReport` context; the matching scene in FurloughReport answers
/// it. A report can't tell the app how tall its content is, so each context is shaped to fit a
/// height the app already knows.
extension DeviceActivityReport.Context {
    static func rank(_ position: Int) -> Self { Self("rank-\(position)") }
}

struct UsageEntry: Hashable, @unchecked Sendable {
    var key: String
    var name: String
    var histogram: UsageHistogram
    var applicationToken: ApplicationToken?
    var webDomainToken: WebDomainToken?

    var ranked: (key: String, name: String, histogram: UsageHistogram) { (key, name, histogram) }

    var targetKind: TargetKind? {
        if let applicationToken { return .application(applicationToken) }
        if let webDomainToken { return .webDomain(webDomainToken) }
        return nil
    }

    var plainName: String {
        if let domain = UsageAnalysis.domain(inKey: key) { return domain }
        return name == key ? "This app" : name
    }

    var isNamed: Bool { targetKind != nil || name != key }
}

struct UsageSummary: Sendable {
    var entries: [UsageEntry] = []
    var interval: DateInterval?
    var daysObserved = UsageHistogram.oneWeek

    var totalDays: Int { daysObserved.reduce(0, +) }
    var totalMinutesPerDay: Double {
        totalDays == 0 ? 0 : entries.reduce(0) { $0 + $1.histogram.totalMinutes } / Double(totalDays)
    }
    var recommendations: [Recommendation] { UsageAnalysis.rank(entries.map(\.ranked)) }
    func entry(for recommendation: Recommendation) -> UsageEntry? {
        entries.first { $0.key == recommendation.key }
    }

    func folded(in config: Config) -> UsageSummary {
        let folding = UsageAnalysis.folding(
            entries.map { ($0.key, $0.targetKind, $0.histogram.totalMinutes) },
            in: config
        )
        guard !folding.isEmpty else { return self }
        var byKey = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for (from, into) in folding where from != into {
            guard let half = byKey.removeValue(forKey: from), var carrier = byKey[into] else { continue }
            carrier.histogram.merge(half.histogram)
            byKey[into] = carrier
        }
        var folded = self
        folded.entries = byKey.values.sorted { $0.key < $1.key }
        return folded
    }
}

enum UsageCollector {
    /// Ask for hourly segments — a daily one lands whole on midnight. Days observed are read off
    /// the data itself (first segment to last), since a report scene is never told what date
    /// range the app asked for.
    static func collect<Data: AsyncSequence>(
        _ data: Data,
        calendar: Calendar = .current
    ) async throws -> UsageSummary where Data.Element == DeviceActivityData {
        var entries: [String: UsageEntry] = [:]
        var earliest: Date?
        var latest: Date?

        for try await datum in data {
            for await segment in datum.activitySegments {
                let start = segment.dateInterval.start
                earliest = min(earliest ?? start, start)
                latest = max(latest ?? segment.dateInterval.end, segment.dateInterval.end)
                let weekday = calendar.component(.weekday, from: start)
                let hour = calendar.component(.hour, from: start)

                for await category in segment.categories {
                    for await activity in category.applications {
                        let app = activity.application
                        guard let key = app.bundleIdentifier ?? app.token.map({ "app:\($0.hashValue)" }) else { continue }
                        var entry = entries[key] ?? UsageEntry(
                            key: key,
                            name: app.localizedDisplayName
                                ?? app.bundleIdentifier.flatMap(Brand.name(forKey:))
                                ?? app.bundleIdentifier
                                ?? "This app",
                            histogram: UsageHistogram(),
                            applicationToken: app.token
                        )
                        entry.histogram.add(
                            weekday: weekday,
                            hour: hour,
                            minutes: activity.totalActivityDuration / 60,
                            pickups: activity.numberOfPickups
                        )
                        entries[key] = entry
                    }
                    for await activity in category.webDomains {
                        let site = activity.webDomain
                        guard let key = site.domain.map(UsageAnalysis.webKey) ?? site.token.map({ UsageAnalysis.webKey("\($0.hashValue)") }) else { continue }
                        var entry = entries[key] ?? UsageEntry(
                            key: key,
                            name: site.domain ?? "This website",
                            histogram: UsageHistogram(),
                            webDomainToken: site.token
                        )
                        entry.histogram.add(weekday: weekday, hour: hour, minutes: activity.totalActivityDuration / 60)
                        entries[key] = entry
                    }
                }
            }
        }

        var summary = UsageSummary()
        if let earliest, let latest, earliest < latest {
            let interval = DateInterval(start: earliest, end: latest)
            summary.interval = interval
            summary.daysObserved = UsageHistogram.daysObserved(in: interval, calendar: calendar)
        }
        summary.entries = entries.values
            .map { entry in
                var dated = entry
                dated.histogram.daysObserved = summary.daysObserved
                return dated
            }
            .sorted { $0.key < $1.key }
        return summary
    }
}
