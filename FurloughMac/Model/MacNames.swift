import Foundation

@MainActor
enum MacNames {
    @discardableResult
    static func adopt(_ config: inout Config, name: (String) -> String?) -> Bool {
        var moved = false
        for index in config.targets.indices {
            let target = config.targets[index]
            guard target.systemName?.isEmpty ?? true else { continue }
            switch target.kind {
            case .macApp(let bundleID):
                guard let real = name(bundleID) else { continue }
                config.targets[index].systemName = real
                if target.nickname == real { config.targets[index].nickname = "" }
                moved = true
            case .host(let host):
                guard target.nickname == host else { continue }
                config.targets[index].nickname = ""
                moved = true
            }
        }
        return moved
    }
}
