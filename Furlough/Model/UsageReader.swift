import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// What the app asks Screen Time for, and — on iOS 26.4 with data access — the numbers in its
/// own hands. Data access needs the Family Controls App & Website Usage capability, which
/// makes the authorization prompt all-or-nothing; Apple grants it to App Store customers only
/// in the EU, dev builds anywhere (`FamilyActivityData`). Without it, `hasDataAccess` stays
/// false and the report extension is the only window — the app hosts its cards but never sees
/// a number.
enum UsageReader {
    static let days = 14

    static func interval(calendar: Calendar = .current, now: Date = .now) -> DateInterval {
        let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        return DateInterval(start: start, end: now)
    }

    static func filter(calendar: Calendar = .current) -> DeviceActivityFilter {
        DeviceActivityFilter(segment: .hourly(during: interval(calendar: calendar)), users: .all, devices: .init([.iPhone, .iPad]))
    }

    static func filter(for kind: TargetKind, calendar: Calendar = .current) -> DeviceActivityFilter {
        let segment = DeviceActivityFilter.SegmentInterval.hourly(during: interval(calendar: calendar))
        let devices = DeviceActivityFilter.Devices([.iPhone, .iPad])
        switch kind {
        case .application(let token):
            return DeviceActivityFilter(segment: segment, users: .all, devices: devices, applications: [token])
        case .webDomain(let token):
            return DeviceActivityFilter(segment: segment, users: .all, devices: devices, webDomains: [token])
        case .category(let token):
            return DeviceActivityFilter(segment: segment, users: .all, devices: devices, categories: [token])
        case .host:
            // DeviceActivity works in tokens; a filter naming none would report the whole
            // device. UsageView never asks for a report on a typed host, so this never fires.
            return DeviceActivityFilter(segment: segment, users: .all, devices: devices, applications: [])
        }
    }

    static func hasDataAccess(_ status: AuthorizationStatus) -> Bool {
        guard #available(iOS 26.4, *) else { return false }
        return status == .approvedWithDataAccess
    }

    static var hasDataAccess: Bool { hasDataAccess(AuthorizationCenter.shared.authorizationStatus) }

    @available(iOS 26.4, *)
    static func summary(calendar: Calendar = .current) async throws -> UsageSummary {
        try await UsageCollector.collect(
            DeviceActivityData.activityData(filteredBy: filter(calendar: calendar), using: .cached),
            calendar: calendar
        )
    }

    /// Timeout for a Screen Time query: the installed-apps round trip usually answers in a
    /// second or two but can hang indefinitely, which used to leave "Asking Screen Time…" on
    /// screen for minutes.
    static let patience: Duration = .seconds(12)

    struct Unanswered: LocalizedError {
        var errorDescription: String? { "Screen Time did not answer." }
    }

    @available(iOS 26.4, *)
    static func fillingTokens(in summary: UsageSummary, within limit: Duration) async throws -> Naming {
        try await within(limit) { try await fillingTokens(in: summary) }
    }

    @available(iOS 26.4, *)
    static func kind(forKey key: String, within limit: Duration) async throws -> TargetKind? {
        guard let encoded = try await within(limit, { try await encodedKinds()[key] }) else { return nil }
        return try JSONDecoder().decode(TargetKind.self, from: encoded)
    }

    @available(iOS 26.4, *)
    static func kinds(forKeys keys: [String], within limit: Duration) async throws -> [String: TargetKind] {
        let encoded = try await within(limit) { try await encodedKinds() }
        let decoder = JSONDecoder()
        var found: [String: TargetKind] = [:]
        for key in keys {
            guard let data = encoded[key] else { continue }
            found[key] = try decoder.decode(TargetKind.self, from: data)
        }
        return found
    }

    /// `ask`, or `Unanswered` when it has not come back within `limit`. Races a detached task
    /// against a timer rather than cancelling `ask`: `installedApplications` sometimes never
    /// returns and does not honor cancellation, so a real timeout has to abandon it rather than
    /// wait for it to acknowledge cancellation. The straggler isn't cancelled either — it's left
    /// to complete and fill `Enumeration`'s cache, so asking again later costs nothing.
    private static func within<Answer: Sendable>(
        _ limit: Duration,
        _ ask: @escaping @Sendable () async throws -> Answer
    ) async throws -> Answer {
        let race = Race<Answer>()
        Task.detached(priority: .userInitiated) {
            do { await race.settle(.answered(try await ask())) }
            catch { await race.settle(.refused(error.localizedDescription)) }
        }
        let timer = Task.detached(priority: .utility) {
            try? await Task.sleep(for: limit)
            await race.settle(.unanswered)
        }
        defer { timer.cancel() }
        let outcome = await withTaskCancellationHandler {
            await race.first()
        } onCancel: {
            Task { await race.settle(.unanswered) }
        }
        switch outcome {
        case .answered(let answer): return answer
        case .unanswered: throw Unanswered()
        case .refused(let reason): throw Refused(reason)
        }
    }

    struct Refused: LocalizedError {
        var errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    private enum Outcome<Answer: Sendable>: Sendable {
        case answered(Answer)
        case refused(String)
        case unanswered
    }

    private actor Race<Answer: Sendable> {
        private var outcome: Outcome<Answer>?
        private var waiting: CheckedContinuation<Outcome<Answer>, Never>?

        func settle(_ result: Outcome<Answer>) {
            guard outcome == nil else { return }
            outcome = result
            if let waiting {
                self.waiting = nil
                waiting.resume(returning: result)
            }
        }

        func first() async -> Outcome<Answer> {
            if let outcome { return outcome }
            return await withCheckedContinuation { waiting = $0 }
        }
    }

    struct Naming: Sendable {
        var summary: UsageSummary
        var answered: Bool
    }

    /// The fortnight with its tokens filled in, out of a fresh answer from Screen Time. Data
    /// access hands over minutes and a bundle identifier only — no token, so without this every
    /// card says "This app" over a blank tile with nothing for Apply to write a rule on.
    /// Always re-walks the installed list even for entries that already have a cached token,
    /// since those are exactly the ones most worth re-checking against what's installed now.
    @available(iOS 26.4, *)
    static func fillingTokens(in summary: UsageSummary) async throws -> Naming {
        let kinds = try await encodedKinds()
        // An empty answer means the query failed — resolving against it would strip every
        // token the cache just supplied.
        guard !kinds.isEmpty else { return Naming(summary: summary, answered: false) }
        return Naming(summary: try fillingTokens(in: summary, from: kinds), answered: true)
    }

    static func fillingTokens(in summary: UsageSummary, from kinds: [String: Data]) throws -> UsageSummary {
        let decoder = JSONDecoder()
        var filled = summary
        filled.entries = try summary.entries.map { entry in
            var found = entry
            found.applicationToken = nil
            found.webDomainToken = nil
            guard let encoded = kinds[entry.key] else { return found }
            switch try decoder.decode(TargetKind.self, from: encoded) {
            case .application(let token): found.applicationToken = token
            case .webDomain(let token): found.webDomainToken = token
            default: break
            }
            return found
        }
        return filled
    }

    static func cachedKinds() -> [String: Data]? {
        guard let cache = SharedStore.tokenCache(), !cache.entries.isEmpty else { return nil }
        return cache.entries
    }

    @available(iOS 26.4, *)
    static func warmTokens() {
        Task.detached(priority: .userInitiated) { _ = try? await encodedKinds() }
    }

    /// Everything installed and visited, keyed like `UsageCollector` keys an entry, as encoded
    /// `TargetKind`s — cached on the way past so the next visit skips the query. Deduplicated
    /// through `Enumeration`: several callers (usage page, activation, arrivals) each walk
    /// every app on the phone, and firing them concurrently would queue up inside Screen Time
    /// and make every caller pay for all of them.
    @available(iOS 26.4, *)
    private static func encodedKinds() async throws -> [String: Data] {
        try await Enumeration.shared.kinds()
    }

    private actor Enumeration {
        static let shared = Enumeration()
        private var asking: Task<[String: Data], any Error>?

        @available(iOS 26.4, *)
        func kinds() async throws -> [String: Data] {
            if let asking { return try await asking.value }
            let question = Task<[String: Data], any Error> {
                let kinds = try await UsageReader.queryKinds()
                if let fresh = TokenCache.refreshed(with: kinds) { SharedStore.save(fresh) }
                return kinds
            }
            asking = question
            defer { asking = nil }
            return try await question.value
        }
    }

    @available(iOS 26.4, *)
    @concurrent
    private static func queryKinds() async throws -> [String: Data] {
        let encoder = JSONEncoder()
        var kinds: [String: Data] = [:]
        for app in try await FamilyActivityData.shared.installedApplications {
            guard let identifier = app.bundleIdentifier, let token = app.token else { continue }
            kinds[identifier] = try encoder.encode(TargetKind.application(token))
        }
        for site in try await FamilyActivityData.shared.visitedWebDomains {
            guard let domain = site.domain, let token = site.token else { continue }
            kinds["web:\(domain)"] = try encoder.encode(TargetKind.webDomain(token))
        }
        return kinds
    }

    /// Every installed app and visited site, keyed by `TargetKind` — the inverse of a target,
    /// which holds an opaque token and wants an identity. Data access only (EU customers, dev
    /// builds anywhere); everything reading it must work without it too — see
    /// `AppModel.nameFromTables`. Prefers the cache over a fresh query so an activation
    /// (`AppModel.nameUnnamedTargets`) doesn't pay to enumerate every app on the phone.
    @available(iOS 26.4, *)
    static func identities() async throws -> [TargetKind: String] {
        let kinds: [String: Data]
        if let cached = cachedKinds() {
            kinds = cached
        } else {
            kinds = try await encodedKinds()
        }
        var identities: [TargetKind: String] = [:]
        let decoder = JSONDecoder()
        for (key, encoded) in kinds {
            identities[try decoder.decode(TargetKind.self, from: encoded)] = key
        }
        return identities
    }

    @available(iOS 26.4, *)
    static func kind(forKey key: String) async throws -> TargetKind? {
        guard let encoded = try await encodedKinds()[key] else { return nil }
        return try JSONDecoder().decode(TargetKind.self, from: encoded)
    }
}
