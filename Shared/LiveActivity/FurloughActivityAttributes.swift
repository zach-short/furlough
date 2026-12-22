import ActivityKit
import Foundation

struct FurloughActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var openNames: [String]
        var note: String
        var warned = false
        var budgetMinutes: Int?
        var budgetDeadline: Date?

        init(
            openNames: [String],
            note: String,
            warned: Bool = false,
            budgetMinutes: Int? = nil,
            budgetDeadline: Date? = nil
        ) {
            self.openNames = openNames
            self.note = note
            self.warned = warned
            self.budgetMinutes = budgetMinutes
            self.budgetDeadline = budgetDeadline
        }

        /// `warned` arrived after the first activities were started, so its absence must decode.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            openNames = try container.decode([String].self, forKey: .openNames)
            note = try container.decode(String.self, forKey: .note)
            warned = try container.decodeIfPresent(Bool.self, forKey: .warned) ?? false
            budgetMinutes = try container.decodeIfPresent(Int.self, forKey: .budgetMinutes)
            budgetDeadline = try container.decodeIfPresent(Date.self, forKey: .budgetDeadline)
        }
    }

    var windowStart: Date
    var windowEnd: Date
}
