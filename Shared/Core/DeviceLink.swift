import Foundation

enum LinkChoice: String, Codable, CaseIterable, Sendable {
    case always
    case ask
    case never

    var title: String {
        switch self {
        case .always: "Always"
        case .ask: "Ask"
        case .never: "Never"
        }
    }
}

struct LinkPreferences: Codable, Equatable, Sendable {
    var companionSite: LinkChoice = .always
    var sendAdditions: LinkChoice = .ask
    var acceptAdditions: LinkChoice = .ask
}

struct LinkedDevice: Codable, Equatable, Identifiable, Sendable {
    var id: String
    /// iOS stopped telling third-party apps the device name in iOS 16, so on a phone this is
    /// typed in the guide; the Mac offers `Host.localizedName`.
    var name: String
    var platform: AnchorRecord.Platform
    var enrolledAt: Date
    var lastSeen: Date
    var canRelease: Bool

    static func defaultName(for platform: AnchorRecord.Platform) -> String {
        switch platform {
        case .phone: "iPhone"
        case .pad: "iPad"
        case .mac: "Mac"
        }
    }
}

struct Revocation: Codable, Equatable, Sendable {
    var by: String
    var at: Date
}

enum DeviceLink {
    // MARK: The roster

    struct Roster: Equatable, Sendable {
        var devices: [LinkedDevice] = []
        var revoked: [String: Revocation] = [:]

        var linked: [LinkedDevice] {
            devices.filter { device in
                guard let revocation = revoked[device.id] else { return true }
                return revocation.at < device.enrolledAt
            }
            .sorted { $0.enrolledAt < $1.enrolledAt }
        }

        func isLinked(_ id: String) -> Bool { linked.contains { $0.id == id } }

        func device(_ id: String) -> LinkedDevice? { linked.first { $0.id == id } }

        func others(than id: String) -> [LinkedDevice] { linked.filter { $0.id != id } }

        func hasKey(besides id: String) -> Bool { others(than: id).contains(where: \.canRelease) }

        func othersDescription(than id: String) -> String {
            let names = others(than: id).map(\.name)
            switch names.count {
            case 0: return "your other devices"
            case 1: return "your \(names[0])"
            case 2: return "your \(names[0]) and \(names[1])"
            default: return "your \(names.dropLast().joined(separator: ", ")) and \(names.last!)"
            }
        }
    }

    // MARK: Leaving

    enum LeaveRefusal: Equatable, Sendable {
        case anchored

        var message: String {
            switch self {
            case .anchored:
                "The anchor is down. Scan your tag to release it, and then any device can be taken off the link."
            }
        }
    }

    static func leaveRefusal(anchorHoldsHere: Bool, anchorHoldsOnLink: Bool) -> LeaveRefusal? {
        anchorHoldsHere || anchorHoldsOnLink ? .anchored : nil
    }

    static func recordHolds(_ record: AnchorRecord?, now: Date) -> Bool {
        guard let record, record.isAnchored else { return false }
        guard let until = record.until else { return true }
        return now < until
    }

    // MARK: Joining

    static func grandfathers(lastHeard: Date?, phoneSeen: Bool) -> Bool {
        lastHeard != nil || phoneSeen
    }

    static func entry(
        id: String,
        name: String,
        platform: AnchorRecord.Platform,
        existing: LinkedDevice?,
        now: Date
    ) -> LinkedDevice {
        LinkedDevice(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? LinkedDevice.defaultName(for: platform)
                : name.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: platform,
            enrolledAt: existing?.enrolledAt ?? now,
            lastSeen: now,
            canRelease: platform == .phone
        )
    }

    // MARK: The guide

    struct Step: Identifiable, Equatable, Sendable {
        var title: String
        var detail: String
        var id: String { title }
    }

    static func steps(platform: AnchorRecord.Platform) -> [Step] {
        let here = platform == .mac ? "this Mac" : (platform == .pad ? "this iPad" : "this iPhone")
        let release: String = switch platform {
        case .phone: "Scanning your tag on this iPhone releases it everywhere."
        case .pad, .mac: "Only an iPhone's tag releases it — \(here) has no reader, so the link needs an iPhone on it before \(here) will drop."
        }
        return [
            Step(
                title: "It rides on your iCloud",
                detail: "Furlough keeps a few small records in the key-value store under your own Apple Account. There is no Furlough server and no account of ours; Apple carries it, and it works with the devices apart."
            ),
            Step(
                title: "The Anchor crosses",
                detail: "Drop the anchor on any linked device and every linked device locks. \(release)"
            ),
            Step(
                title: "Names cross, never rules",
                detail: "When you add something here, the other devices can be told its name — YouTube, youtube.com — and each one blocks what it can find. Your rules, your list and Apple's Screen Time tokens never leave \(here)."
            ),
            Step(
                title: "You choose what travels",
                detail: "Whether \(here) sends what you add, and whether it takes what the others add, are each Always, Ask or Never — and any device can be taken off the link, except while the anchor is down."
            ),
        ]
    }
}

// MARK: - This device's side of it

extension DeviceLink {
    private static let enrolledKey = "furlough.link.enrolled"
    private static let decidedKey = "furlough.link.decided"
    private static let nameKey = "furlough.link.name"
    private static let platformKey = "furlough.link.platform"
    private static let watermarksKey = "furlough.link.watermarks"
    private static let sequenceKey = "furlough.link.sequence"
    private static let declinedKey = "furlough.link.declined"

    static var isEnrolled: Bool { SharedStore.defaults.bool(forKey: enrolledKey) }

    static var name: String {
        SharedStore.defaults.string(forKey: nameKey) ?? LinkedDevice.defaultName(for: AnchorSync.platform)
    }

    @discardableResult
    static func decideGrandfathering(now: Date) -> Bool {
        guard !SharedStore.defaults.bool(forKey: decidedKey) else { return false }
        SharedStore.defaults.set(true, forKey: decidedKey)
        guard grandfathers(lastHeard: AnchorSync.lastHeard, phoneSeen: AnchorSync.phoneSeen) else { return false }
        enroll(name: name, now: now)
        SharedStore.log("link: this device was already linked, and stays on the link")
        return true
    }

    static func enroll(name: String, now: Date) {
        let id = AnchorSync.deviceID
        let entry = DeviceLink.entry(
            id: id, name: name, platform: AnchorSync.platform, existing: roster().device(id), now: now
        )
        AnchorCloud.write(entry, key: deviceKey(id))
        AnchorCloud.remove(key: revokeKey(id))
        SharedStore.defaults.set(entry.name, forKey: nameKey)
        SharedStore.defaults.set(true, forKey: enrolledKey)
    }

    static func touch(now: Date) {
        guard isEnrolled else { return }
        enroll(name: name, now: now)
    }

    @discardableResult
    static func leave(anchorHoldsHere: Bool, now: Date) -> LeaveRefusal? {
        if let refusal = leaveRefusal(anchorHoldsHere: anchorHoldsHere, anchorHoldsOnLink: recordHolds(AnchorCloud.read(), now: now)) {
            return refusal
        }
        let id = AnchorSync.deviceID
        AnchorCloud.remove(key: deviceKey(id))
        AnchorCloud.remove(key: addsKey(id))
        SharedStore.defaults.set(false, forKey: enrolledKey)
        SharedStore.log("link: this device left the link")
        return nil
    }

    @discardableResult
    static func revoke(_ id: String, anchorHoldsHere: Bool, now: Date) -> LeaveRefusal? {
        if let refusal = leaveRefusal(anchorHoldsHere: anchorHoldsHere, anchorHoldsOnLink: recordHolds(AnchorCloud.read(), now: now)) {
            return refusal
        }
        AnchorCloud.write(Revocation(by: AnchorSync.deviceID, at: now), key: revokeKey(id))
        SharedStore.log("link: took \(id.prefix(8)) off the link")
        return nil
    }

    @discardableResult
    static func obeyRevocation() -> Bool {
        guard isEnrolled else { return false }
        let id = AnchorSync.deviceID
        let read = roster()
        guard !read.isLinked(id), read.devices.contains(where: { $0.id == id }) || read.revoked[id] != nil else { return false }
        AnchorCloud.remove(key: deviceKey(id))
        AnchorCloud.remove(key: addsKey(id))
        SharedStore.defaults.set(false, forKey: enrolledKey)
        SharedStore.log("link: another device took this one off the link")
        return true
    }

    static func roster() -> Roster {
        var roster = Roster()
        for key in AnchorCloud.keys(withPrefix: devicePrefix) {
            if let device: LinkedDevice = AnchorCloud.read(key: key) { roster.devices.append(device) }
        }
        for key in AnchorCloud.keys(withPrefix: revokePrefix) {
            if let revocation: Revocation = AnchorCloud.read(key: key) {
                roster.revoked[String(key.dropFirst(revokePrefix.count))] = revocation
            }
        }
        return roster
    }

    static func others() -> [LinkedDevice] { roster().others(than: AnchorSync.deviceID) }

    // MARK: Additions: this device's sequence and what it has seen

    static func nextAdditionSequence() -> Int {
        let next = SharedStore.defaults.integer(forKey: sequenceKey) + 1
        SharedStore.defaults.set(next, forKey: sequenceKey)
        return next
    }

    static var watermarks: [String: Int] {
        get { SharedStore.defaults.dictionary(forKey: watermarksKey) as? [String: Int] ?? [:] }
        set { SharedStore.defaults.set(newValue, forKey: watermarksKey) }
    }

    static var declined: Set<String> {
        get { Set(SharedStore.defaults.stringArray(forKey: declinedKey) ?? []) }
        set { SharedStore.defaults.set(Array(newValue).sorted(), forKey: declinedKey) }
    }

    #if DEBUG || TESTING_TOOLS
    static func forget() {
        let id = AnchorSync.deviceID
        AnchorCloud.remove(key: deviceKey(id))
        AnchorCloud.remove(key: addsKey(id))
        AnchorCloud.remove(key: revokeKey(id))
        for key in [enrolledKey, decidedKey, nameKey, platformKey, watermarksKey, sequenceKey, declinedKey] {
            SharedStore.defaults.removeObject(forKey: key)
        }
    }
    #endif

    // MARK: Keys

    static let devicePrefix = "furlough.device."
    static let revokePrefix = "furlough.revoke."
    static let addsPrefix = "furlough.adds."

    static func deviceKey(_ id: String) -> String { devicePrefix + id }
    static func revokeKey(_ id: String) -> String { revokePrefix + id }
    static func addsKey(_ id: String) -> String { addsPrefix + id }
}
