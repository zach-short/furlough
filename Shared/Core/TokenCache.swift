import Foundation

struct TokenCache: Codable, Equatable, Sendable {
    var entries: [String: Data] = [:]
    var savedAt: Date = .distantPast

    /// Replaced whole, never merged: a deleted app must drop out, or its token would linger
    /// forever pointing at nothing. Nil for an empty answer, since that means a failed query
    /// (matching `UsageReader.Naming.answered`), not an empty phone — a failed query must not
    /// wipe a good cache.
    static func refreshed(with answer: [String: Data], now: Date = .now) -> TokenCache? {
        guard !answer.isEmpty else { return nil }
        return TokenCache(entries: answer, savedAt: now)
    }

    var count: Int { entries.count }

    var byteCount: Int { entries.values.reduce(0) { $0 + $1.count } }

    func age(at now: Date = .now) -> String {
        guard savedAt > .distantPast else { return "an unknown time" }
        let seconds = Int(now.timeIntervalSince(savedAt).rounded(.down))
        guard seconds >= 60 else { return "under a minute" }
        let minutes = seconds / 60
        if minutes < 60 { return minutes == 1 ? "1 minute" : "\(minutes) minutes" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        let days = hours / 24
        return days == 1 ? "1 day" : "\(days) days"
    }

    private enum CodingKeys: String, CodingKey { case entries, savedAt }

    init(entries: [String: Data] = [:], savedAt: Date = .distantPast) {
        self.entries = entries
        self.savedAt = savedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([String: Data].self, forKey: .entries) ?? [:]
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
    }
}
