import Foundation

extension Config {
    var hasAnyHost: Bool {
        targets.contains { !$0.hosts.isEmpty } || anchor.kinds.contains(where: \.isHost)
    }
}
