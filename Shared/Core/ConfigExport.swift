import Foundation

struct ConfigExport: Codable, Equatable {
    static let currentVersion = 1

    var version = ConfigExport.currentVersion
    var platform: Platform
    var exportedAt: Date
    var appVersion: String?
    var loosenDelayHours: Int
    var targets: [ExportedTarget]

    enum Platform: String, Codable {
        case iOS = "ios"
        case mac

        static var current: Platform {
            #if os(iOS)
            .iOS
            #else
            .mac
            #endif
        }
    }
}

extension ConfigExport {
    static func current(_ state: SharedState = SharedStore.load()) -> ConfigExport {
        ConfigExport(
            platform: .current,
            exportedAt: .now,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            loosenDelayHours: state.config.loosenDelayHours,
            targets: state.config.targets.map(ExportedTarget.init)
        )
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> ConfigExport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ConfigExport.self, from: data)
    }

    var suggestedFilename: String {
        let day = exportedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        return "Furlough Setup \(day)"
    }
}

struct ExportedTarget: Codable, Equatable {
    enum Kind: String, Codable { case app, website, category }

    enum Tier: String, Codable {
        case essential, useful, idle, hazard

        init(_ utility: Utility) {
            switch utility {
            case .essential: self = .essential
            case .useful: self = .useful
            case .idle: self = .idle
            case .hazard: self = .hazard
            }
        }

        var utility: Utility {
            switch self {
            case .essential: .essential
            case .useful: .useful
            case .idle: .idle
            case .hazard: .hazard
            }
        }
    }

    var kind: Kind
    var identifier: String?
    var name: String?
    var nickname: String?
    var utility: Tier?
    var rule: Rule?
    var alsoBlocks: [String]?
}

extension ExportedTarget {
    init(_ target: Target) {
        switch target.kind {
        #if os(iOS)
        case .application:
            kind = .app
            identifier = nil
        case .webDomain:
            kind = .website
            identifier = nil
        case .category:
            kind = .category
            identifier = nil
        case .host(let host):
            kind = .website
            identifier = host
        #else
        case .macApp(let bundleID):
            kind = .app
            identifier = bundleID
        case .host(let host):
            kind = .website
            identifier = host
        #endif
        }
        name = (target.systemName?.isEmpty ?? true) ? nil : target.systemName
        nickname = target.nickname.isEmpty ? nil : target.nickname
        utility = target.utilityLevel.map(Tier.init)
        rule = target.rule
        let linked = (target.also ?? []).compactMap(\.hostName)
        alsoBlocks = linked.isEmpty ? nil : linked
    }
}
