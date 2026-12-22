import Foundation

enum Half: String, CaseIterable, Codable, Sendable {
    case rules
    case anchor

    var title: String {
        switch self {
        case .rules: "Rules"
        case .anchor: "Anchor"
        }
    }

    var other: Half { self == .rules ? .anchor : .rules }

    var icon: String {
        switch self {
        case .rules: "hourglass"
        case .anchor: "wave.3.right"
        }
    }
}
