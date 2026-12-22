import Foundation

struct SharedAddition: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var sequence: Int
    var title: String
    var isApp: Bool
    var bundleIDs: [String]
    var hosts: [String]
    var rule: Rule?
    var half: Half
    var origin: String
    var platform: AnchorRecord.Platform
    var addedAt: Date
}

enum SharedAdditions {
    /// How many of a device's additions the ring keeps. Enough to cover a week away; small
    /// enough that the whole store stays far under iCloud's megabyte.
    static let ringSize = 20

    // MARK: Saying what was added

    static func describe(
        _ target: Target,
        half: Half,
        origin: String,
        platform: AnchorRecord.Platform,
        sequence: Int,
        now: Date
    ) -> SharedAddition? {
        let learned = (target.systemName?.isEmpty ?? true) ? nil : target.systemName
        var title: String
        var bundleIDs: [String] = []
        var hosts = target.hosts
        var isApp = false
        var pair: Companions.Pair?

        switch target.kind {
        #if os(iOS)
        case .application:
            guard let learned else { return nil }
            title = learned
            isApp = true
            pair = Companions.pair(forBundleID: "", name: learned)
        case .webDomain:
            guard let learned else { return nil }
            guard let domain = Hosts.normalize(learned) else { return nil }
            title = domain
            hosts.append(domain)
            pair = Companions.pair(forHost: domain)
        case .category:
            return nil
        #else
        case .macApp(let bundleID):
            isApp = true
            bundleIDs = [Companions.normalize(bundleID: bundleID)]
            pair = Companions.pair(forBundleID: bundleID, name: learned ?? "")
            title = learned ?? pair?.title ?? bundleID
        #endif
        case .host(let host):
            title = host
            pair = Companions.pair(forHost: host)
        }

        if let pair {
            title = isApp ? pair.title : title
            bundleIDs = unique(bundleIDs + pair.bundleIDs)
        }
        hosts = unique(hosts)
        return SharedAddition(
            id: target.id,
            sequence: sequence,
            title: title,
            isApp: isApp,
            bundleIDs: bundleIDs,
            hosts: hosts,
            rule: target.rule,
            half: half,
            origin: origin,
            platform: platform,
            addedAt: now
        )
    }

    static func describe(
        anchorKind kind: TargetKind,
        name: String?,
        in config: Config,
        origin: String,
        platform: AnchorRecord.Platform,
        now: Date
    ) -> SharedAddition? {
        if let target = config.target(kind: kind) {
            return describe(target, half: .anchor, origin: origin, platform: platform, sequence: 0, now: now)
        }
        var standIn = Target(kind: kind)
        standIn.systemName = name
        guard var addition = describe(standIn, half: .anchor, origin: origin, platform: platform, sequence: 0, now: now)
        else { return nil }
        addition.id = anchorID(forTitle: addition.title)
        return addition
    }

    static func anchorList(
        in config: Config,
        names: () -> [TargetKind: String],
        settled: Set<String>,
        origin: String,
        platform: AnchorRecord.Platform,
        now: Date
    ) -> [SharedAddition] {
        guard !config.anchor.anchorsEverything, !config.anchor.kinds.isEmpty else { return [] }
        var learned: [TargetKind: String]?
        var offers: [SharedAddition] = []
        var seen = settled
        for kind in config.anchor.kinds {
            if learned == nil, config.target(kind: kind) == nil { learned = names() }
            guard let addition = describe(
                anchorKind: kind, name: learned?[kind], in: config,
                origin: origin, platform: platform, now: now
            ) else { continue }
            guard seen.insert(Companions.normalize(name: addition.title)).inserted else { continue }
            offers.append(addition)
        }
        return offers
    }

    /// The stable id for an addition about something the anchor alone holds, so the ring
    /// replaces rather than repeats. Derived, not `hashValue` (which Swift reseeds per process):
    /// FNV-1a twice, salted, for the sixteen bytes, with version/variant nibbles set to form a
    /// valid UUID.
    static func anchorID(forTitle title: String) -> UUID {
        let key = Companions.normalize(name: title)
        var bytes = octets(fnv1a(key, seed: 0xcbf2_9ce4_8422_2325))
            + octets(fnv1a(key, seed: 0x9e37_79b9_7f4a_7c15))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private static func fnv1a(_ string: String, seed: UInt64) -> UInt64 {
        var hash = seed
        for byte in Array(string.utf8) {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    private static func octets(_ value: UInt64) -> [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: value >> (56 - $0 * 8)) }
    }

    static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    static func appended(_ ring: [SharedAddition], _ addition: SharedAddition) -> [SharedAddition] {
        var ring = ring.filter { $0.id != addition.id }
        ring.append(addition)
        ring.sort { $0.sequence < $1.sequence }
        return Array(ring.suffix(ringSize))
    }

    // MARK: Hearing what was added

    static func unseen(
        rings: [String: [SharedAddition]],
        watermarks: [String: Int],
        declined: Set<String> = [],
        thisDevice: String,
        roster: DeviceLink.Roster
    ) -> [SharedAddition] {
        rings
            .filter { source, _ in source != thisDevice && roster.isLinked(source) }
            .flatMap { source, ring in
                ring.filter { $0.sequence > (watermarks[source] ?? 0) && !declined.contains($0.id.uuidString) }
            }
            .sorted { $0.addedAt < $1.addedAt }
    }

    struct Landing: Equatable, Sendable {
        var addition: SharedAddition
        var existing: UUID?
        var appBundleID: String?
        var appName: String?
        var hosts: [String]
        var appNeedsPicker: Bool
        var rule: Rule?
        var anchors: Bool

        var owesAnchoredApp: Bool { appNeedsPicker && addition.half == .anchor }

        /// True when everything it names is already here, there is no rule to give, the
        /// anchor's list would not change, and no app is owed.
        var isNothing: Bool {
            appBundleID == nil && hosts.isEmpty && rule == nil && !anchors && !owesAnchoredApp
        }

        func summary(from device: String) -> String {
            let act = addition.half == .anchor ? "anchored" : "added"
            var parts: [String] = []
            if let appName { parts.append("the \(appName) app") }
            if !hosts.isEmpty { parts.append(UtilityText.list(hosts)) }
            let picker: String
            switch (appNeedsPicker, addition.half) {
            case (false, _): picker = ""
            case (true, .rules): picker = " The \(addition.title) app itself needs Apple's picker; Furlough will offer it."
            case (true, .anchor): picker = " Furlough adds the \(addition.title) app itself if Screen Time will name it; otherwise Change apps here is the way in."
            }
            let ruled = rule == nil ? "" : " It brings \(LinkedDevice.defaultName(for: addition.platform) == "Mac" ? "your Mac's" : "your \(LinkedDevice.defaultName(for: addition.platform))'s") rule for it."
            guard !parts.isEmpty else {
                let held = anchors ? " Hold it here too?" : ""
                return "\(device) \(act) \(addition.title).\(held)\(ruled)\(picker)"
            }
            let onto = existing == nil ? "" : " — beside what already covers it"
            let held = anchors ? " It goes on the Anchor's list here too." : ""
            return "\(device) \(act) \(addition.title). Block \(UtilityText.list(parts)) here\(onto)?\(held)\(picker)\(ruled)"
        }
    }

    static func landing(
        for addition: SharedAddition,
        in config: Config,
        installed: [String: String],
        companion: LinkChoice,
        now: Date
    ) -> Landing {
        var existing: Target? = addition.hosts.lazy.compactMap { config.target(host: $0) }.first
        #if os(macOS)
        if existing == nil {
            existing = addition.bundleIDs.lazy.compactMap { id in
                config.targets.first { target in
                    target.kinds.contains { kind in
                        if case .macApp(let bundleID) = kind { return Companions.normalize(bundleID: bundleID) == id }
                        return false
                    }
                }
            }.first
        }
        #endif
        if existing == nil {
            let key = Companions.normalize(name: addition.title)
            existing = config.targets.first { target in
                guard let name = target.systemName, !name.isEmpty else { return false }
                if Companions.normalize(name: name) == key { return true }
                if let pair = Companions.pair(forBundleID: "", name: name) { return pair.bundleIDs.contains(where: addition.bundleIDs.contains) }
                return false
            }
        }

        var appBundleID: String?
        var appName: String?
        var appNeedsPicker = false
        if addition.isApp, !(existing?.coversApp ?? false) {
            #if os(macOS)
            if let found = addition.bundleIDs.first(where: { id in
                installed[id] != nil && !config.targets.contains { target in
                    target.kinds.contains { kind in
                        if case .macApp(let bundleID) = kind { return Companions.normalize(bundleID: bundleID) == id }
                        return false
                    }
                }
            }) {
                appBundleID = found
                appName = installed[found] ?? addition.title
            }
            #else
            appNeedsPicker = true
            #endif
        }

        var hosts = addition.hosts
        if companion == .always {
            hosts += Companions.hosts(forBundleID: addition.bundleIDs.first ?? "", name: addition.title)
        }
        hosts = unique(hosts).filter { config.target(host: $0) == nil }

        let rule = (existing?.rule == nil) ? addition.rule : nil

        var anchors = false
        if addition.half == .anchor, !config.anchor.isHolding(at: now), !config.anchor.anchorsEverything {
            let arriving = appBundleID != nil || !hosts.isEmpty
            anchors = arriving || !(existing.map(config.anchor.lists) ?? true)
        }
        return Landing(
            addition: addition,
            existing: existing?.id,
            appBundleID: appBundleID,
            appName: appName,
            hosts: hosts,
            appNeedsPicker: appNeedsPicker,
            rule: rule,
            anchors: anchors
        )
    }

    @discardableResult
    static func land(_ landing: Landing, in config: inout Config, now: Date) -> [UUID] {
        guard !landing.isNothing else { return [] }
        var touched: [UUID] = []
        var hostKinds = landing.hosts.map(TargetKind.host)

        func ruled(_ target: inout Target) {
            guard let rule = landing.rule, target.rule == nil else { return }
            target.rule = rule
            target.undo = RuleUndo(rule: nil, savedAt: now)
        }

        if let existing = landing.existing, let index = config.targets.firstIndex(where: { $0.id == existing }) {
            touched.append(existing)
            #if os(iOS)
            if !hostKinds.isEmpty {
                config.targets[index].also = (config.targets[index].also ?? []) + hostKinds
                hostKinds = []
            }
            #endif
            ruled(&config.targets[index])
        }

        #if os(macOS)
        if let bundleID = landing.appBundleID {
            var app = Target(kind: .macApp(bundleID: bundleID), systemName: landing.appName)
            app.addedAt = now
            ruled(&app)
            config.targets.append(app)
            touched.append(app.id)
        }
        for kind in hostKinds {
            var site = Target(kind: kind)
            site.addedAt = now
            ruled(&site)
            config.targets.append(site)
            touched.append(site.id)
        }
        #else
        if !hostKinds.isEmpty {
            var site = Target(kind: hostKinds.removeFirst())
            if !hostKinds.isEmpty { site.also = hostKinds }
            site.addedAt = now
            ruled(&site)
            config.targets.append(site)
            touched.append(site.id)
        }
        #endif

        if landing.anchors, !config.anchor.isHolding(at: now), !config.anchor.anchorsEverything {
            config.anchor.add(touched.compactMap { config.target(id: $0) })
        }
        return touched
    }
}

// MARK: - iCloud

extension SharedAdditions {
    static func publish(_ addition: SharedAddition, now: Date) {
        let key = DeviceLink.addsKey(AnchorSync.deviceID)
        let ring: [SharedAddition] = AnchorCloud.read(key: key) ?? []
        AnchorCloud.write(appended(ring, addition), key: key)
        DeviceLink.touch(now: now)
        SharedStore.log("link: published \(addition.title) (\(addition.half.rawValue), sequence \(addition.sequence))")
    }

    static func rings() -> [String: [SharedAddition]] {
        var rings: [String: [SharedAddition]] = [:]
        for key in AnchorCloud.keys(withPrefix: DeviceLink.addsPrefix) {
            let source = String(key.dropFirst(DeviceLink.addsPrefix.count))
            guard source != AnchorSync.deviceID else { continue }
            if let ring: [SharedAddition] = AnchorCloud.read(key: key) { rings[source] = ring }
        }
        return rings
    }

    static func pending() -> [SharedAddition] {
        guard DeviceLink.isEnrolled else { return [] }
        return unseen(
            rings: rings(),
            watermarks: DeviceLink.watermarks,
            declined: DeviceLink.declined,
            thisDevice: AnchorSync.deviceID,
            roster: DeviceLink.roster()
        )
    }

    static func markSeen(_ addition: SharedAddition) {
        var marks = DeviceLink.watermarks
        marks[addition.origin] = max(marks[addition.origin] ?? 0, addition.sequence)
        DeviceLink.watermarks = marks
    }

    static func decline(_ addition: SharedAddition) {
        DeviceLink.declined = DeviceLink.declined.union([addition.id.uuidString])
        markSeen(addition)
    }
}
