import Foundation

struct AnchorRecord: Codable, Equatable {
    /// iPad is its own case: it runs the phone app but has no tag reader, so — like the Mac —
    /// it can be anchored but never release. `merge` must not accept a release from it.
    enum Platform: String, Codable, Sendable {
        case phone
        case pad
        case mac
    }

    enum Origin: String, Codable {
        case drop
        case tagScan
        case lift
    }

    var sequence: Int
    var isAnchored: Bool
    var anchoredAt: Date?
    var until: Date?
    var writer: String
    var platform: Platform
    var origin: Origin
    var writtenAt: Date
}

enum AnchorSync {
    private static let deviceKey = "furlough.device.v1"
    private static let phoneSeenKey = "furlough.sync.phoneSeen"
    private static let lastHeardKey = "furlough.sync.lastHeard"

    static var lastHeard: Date? { SharedStore.defaults.object(forKey: lastHeardKey) as? Date }

    static var deviceID: String {
        if let id = SharedStore.defaults.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        SharedStore.defaults.set(id, forKey: deviceKey)
        return id
    }

    static var platform: AnchorRecord.Platform {
        #if os(iOS)
        SharedStore.defaults.string(forKey: platformKey) == AnchorRecord.Platform.pad.rawValue ? .pad : .phone
        #else
        .mac
        #endif
    }

    private static let platformKey = "furlough.link.platform"

    static func notePlatform(isPad: Bool) {
        SharedStore.defaults.set((isPad ? AnchorRecord.Platform.pad : .phone).rawValue, forKey: platformKey)
    }

    static var phoneSeen: Bool { SharedStore.defaults.bool(forKey: phoneSeenKey) }

    static var cutOffWarning: String {
        #if os(iOS)
        """
        Furlough cannot reach iCloud, so the Anchor stops at this iPhone. Dropping it here \
        will not lock your Mac, and scanning your tag will not release one. Turn on iCloud \
        Drive in Settings > your name > iCloud — the Anchor travels on it.
        """
        #else
        """
        Furlough cannot reach iCloud, so the Anchor stops at this Mac. Your iPhone's tag is \
        the only thing that can release an anchor dropped here, and it cannot reach this Mac \
        — so Furlough will not drop one until iCloud is back. Turn on iCloud Drive in System \
        Settings > your name > iCloud — the Anchor travels on it.
        """
        #endif
    }

    #if DEBUG || TESTING_TOOLS
    static func forgetPhone() {
        SharedStore.defaults.removeObject(forKey: phoneSeenKey)
    }
    #endif

    struct LinkStatus: Equatable {
        var cloudAvailable: Bool
        var enrolled = true
        var record: AnchorRecord?
        var thisDevice: String
        var platform: AnchorRecord.Platform
        var lastHeard: Date?

        var otherName: String { platform == .phone ? "Mac" : "iPhone" }

        var isLinked: Bool {
            guard cloudAvailable, enrolled, let record else { return false }
            return record.writer != thisDevice || lastHeard != nil
        }

        var headline: String {
            guard cloudAvailable else { return "Not linked" }
            guard enrolled else { return "Off the link" }
            guard let record else { return "Nothing shared yet" }
            guard record.writer == thisDevice else { return "Linked" }
            guard let lastHeard else { return "Waiting to hear back" }
            return "Linked · last heard \(TimeFormat.clock(lastHeard))"
        }

        func detail(now: Date) -> String {
            guard cloudAvailable else {
                return "Furlough cannot reach iCloud, so nothing can cross between this device and your \(otherName)."
            }
            guard enrolled else {
                return "This device is not on the link, so the Anchor stops here. Link it under Settings > Devices."
            }
            guard let record else {
                return "iCloud is reachable, but neither device has written the Anchor yet. Drop the anchor on either one and it will appear here."
            }
            let when = TimeFormat.clock(record.writtenAt)
            let what = record.isAnchored ? "a drop" : "a release"
            if record.writer == thisDevice {
                guard let lastHeard else {
                    return "The last thing in iCloud is \(what) this device wrote at \(when). Your \(otherName) has not written since, so there is nothing yet to prove it is hearing you."
                }
                return "The last thing in iCloud is \(what) this device wrote at \(when). Your \(otherName) was last read here at \(TimeFormat.clock(lastHeard))."
            }
            let heard = lastHeard.map { " Last read here at \(TimeFormat.clock($0))." } ?? ""
            return "Your \(otherName) wrote \(what) at \(when), and this device has it.\(heard)"
        }
    }

    static func linkStatus() -> LinkStatus {
        LinkStatus(
            cloudAvailable: AnchorCloud.isAvailable,
            enrolled: DeviceLink.isEnrolled,
            record: AnchorCloud.read(),
            thisDevice: deviceID,
            platform: platform,
            lastHeard: lastHeard
        )
    }

    static func record(_ anchor: AnchorProfile, origin: AnchorRecord.Origin, now: Date) -> AnchorRecord {
        AnchorRecord(
            sequence: anchor.sequence,
            isAnchored: anchor.isAnchored,
            anchoredAt: anchor.anchoredAt,
            until: anchor.until,
            writer: deviceID,
            platform: platform,
            origin: origin,
            writtenAt: now
        )
    }

    static func publish(_ anchor: AnchorProfile, origin: AnchorRecord.Origin, now: Date) {
        AnchorCloud.write(record(anchor, origin: origin, now: now))
        SharedStore.log("published the anchor to iCloud (\(origin.rawValue), sequence \(anchor.sequence))")
    }

    @discardableResult
    static func pull(into config: inout Config, now: Date) -> String? {
        // Roster read first: another device may have de-linked this one since last check, and
        // that must land before the record does.
        DeviceLink.obeyRevocation()
        guard DeviceLink.isEnrolled, let remote = AnchorCloud.read() else { return nil }
        guard remote.writer == deviceID || DeviceLink.roster().isLinked(remote.writer) else { return nil }
        if remote.platform == .phone, !phoneSeen {
            SharedStore.defaults.set(true, forKey: phoneSeenKey)
        }
        if remote.writer != deviceID {
            SharedStore.defaults.set(now, forKey: lastHeardKey)
        }
        guard remote.writer != deviceID else { return nil }
        let before = config.anchor
        let merged = merge(local: before, remote: remote, now: now)
        config.anchor = merged.profile
        return merged.profile.isHolding(at: now) != before.isHolding(at: now) || merged.profile.until != before.until
            ? merged.note
            : nil
    }

    static func merge(local: AnchorProfile, remote: AnchorRecord, now: Date) -> (profile: AnchorProfile, note: String) {
        var profile = local
        guard remote.sequence > local.sequence else {
            return (local, "stale record (\(remote.sequence) is not past \(local.sequence))")
        }
        profile.sequence = remote.sequence
        guard remote.isAnchored else {
            guard remote.origin == .tagScan, remote.platform == .phone else {
                return (profile, "refused a release that was not a phone's tag scan")
            }
            guard local.isHolding(at: now) else { return (profile, "released by the phone; already up here") }
            profile.isAnchored = false
            profile.anchoredAt = nil
            profile.until = nil
            return (profile, "released by the phone's tag")
        }
        if let until = remote.until, until <= now {
            return (profile, "a drop already over by this clock")
        }
        if local.isHolding(at: now) {
            let tighter = Policy.tighterUntil(local.until, remote.until)
            guard tighter != local.until else { return (profile, "already anchored here") }
            profile.until = tighter
            return (profile, "hold lengthened by the other device")
        }
        profile.isAnchored = true
        profile.anchoredAt = remote.anchoredAt ?? now
        profile.until = remote.until
        return (profile, "anchored by the other device")
    }

    /// No tag on the Mac, so no `until`. Requires cloud availability (checked first — a
    /// signed-out account makes the roster's answer untrustworthy) and a linked phone
    /// (`hasKey`), since only that phone's tag can ever release it.
    static func macDrop(_ config: inout Config, now: Date, hasKey: Bool, cloudAvailable: Bool) -> Policy.DropRefusal? {
        Policy.liftExpiredAnchor(&config, now: now)
        guard config.anchor.hasSomethingToHold else { return .noList }
        guard cloudAvailable else { return .noCloud }
        guard hasKey else { return .noPhone }
        guard !config.anchor.isAnchored else { return .alreadyAnchored }
        config.anchor.isAnchored = true
        config.anchor.anchoredAt = now
        config.anchor.until = nil
        config.anchor.sequence += 1
        return nil
    }
}

enum AnchorCloud {
    static let key = "furlough.anchor.v1"

    static var changeNotification: Notification.Name { NSUbiquitousKeyValueStore.didChangeExternallyNotification }

    /// Nil means signed out or iCloud Drive off (the store rides on Drive, so a Mac with Drive
    /// off reads/writes only to itself) — not a network check; an offline device still has a
    /// token. Do NOT swap this for `NSUbiquitousKeyValueStore.synchronize()`: on 2026-09-09 it
    /// returned true on a Drive-off Mac while receiving nothing for 30 minutes — it only
    /// confirms the store is configured, never that anything will actually sync.
    static var isAvailable: Bool { FileManager.default.ubiquityIdentityToken != nil }

    static func isAccountChange(_ notification: Notification) -> Bool {
        guard let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int else { return false }
        return reason == NSUbiquitousKeyValueStoreAccountChange
    }

    static func read() -> AnchorRecord? { read(key: key) }

    static func write(_ record: AnchorRecord) { write(record, key: key) }

    static func read<Value: Decodable>(key: String) -> Value? {
        guard let data = NSUbiquitousKeyValueStore.default.data(forKey: key) else { return nil }
        return try? decoder.decode(Value.self, from: data)
    }

    static func write<Value: Encodable>(_ value: Value, key: String) {
        guard let data = try? encoder.encode(value) else { return }
        NSUbiquitousKeyValueStore.default.set(data, forKey: key)
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    static func remove(key: String) {
        NSUbiquitousKeyValueStore.default.removeObject(forKey: key)
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    /// Lets the roster be enumerated without both devices needing to agree on a shared list.
    static func keys(withPrefix prefix: String) -> [String] {
        NSUbiquitousKeyValueStore.default.dictionaryRepresentation.keys.filter { $0.hasPrefix(prefix) }.sorted()
    }

    static func synchronize() {
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    static func clear() {
        NSUbiquitousKeyValueStore.default.removeObject(forKey: key)
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
