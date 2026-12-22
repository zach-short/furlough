import Foundation
import Testing

@Suite("Anchor sync: merging the other device's record")
struct AnchorSyncMergeTests {
    let noon = at(8, 12, 0)

    func local(anchored: Bool, until: Date? = nil, sequence: Int = 3) -> AnchorProfile {
        var anchor = AnchorProfile(kinds: [.host("tiktok.com")])
        anchor.isAnchored = anchored
        anchor.anchoredAt = anchored ? at(8, 9, 0) : nil
        anchor.until = until
        anchor.sequence = sequence
        return anchor
    }

    func record(
        sequence: Int,
        anchored: Bool,
        until: Date? = nil,
        platform: AnchorRecord.Platform = .phone,
        origin: AnchorRecord.Origin = .drop
    ) -> AnchorRecord {
        AnchorRecord(
            sequence: sequence, isAnchored: anchored, anchoredAt: anchored ? at(8, 11, 0) : nil, until: until,
            writer: "other", platform: platform, origin: origin, writtenAt: at(8, 11, 0)
        )
    }

    @Test("a stale record changes nothing, whatever it says")
    func stale() {
        let up = local(anchored: false)
        let same = AnchorSync.merge(local: up, remote: record(sequence: 3, anchored: true), now: noon)
        #expect(same.profile == up)
        let older = AnchorSync.merge(local: up, remote: record(sequence: 2, anchored: true), now: noon)
        #expect(older.profile == up)
        let down = local(anchored: true)
        let release = AnchorSync.merge(local: down, remote: record(sequence: 3, anchored: false, origin: .tagScan), now: noon)
        #expect(release.profile == down)
    }

    @Test("a drop from the other device anchors this one, and the sequence moves on")
    func drop() {
        let merged = AnchorSync.merge(local: local(anchored: false), remote: record(sequence: 4, anchored: true), now: noon)
        #expect(merged.profile.isAnchored)
        #expect(merged.profile.anchoredAt == at(8, 11, 0))
        #expect(merged.profile.until == nil)
        #expect(merged.profile.sequence == 4)
        #expect(merged.profile.kinds == [.host("tiktok.com")])
    }

    @Test("a release is taken only from a phone's tag scan")
    func releaseOnlyFromAPhoneTag() {
        let down = local(anchored: true)
        let fromMac = AnchorSync.merge(local: down, remote: record(sequence: 4, anchored: false, platform: .mac, origin: .tagScan), now: noon)
        #expect(fromMac.profile.isAnchored)
        #expect(fromMac.profile.sequence == 4)
        let lift = AnchorSync.merge(local: down, remote: record(sequence: 5, anchored: false, origin: .lift), now: noon)
        #expect(lift.profile.isAnchored)
        let plainDrop = AnchorSync.merge(local: down, remote: record(sequence: 6, anchored: false, origin: .drop), now: noon)
        #expect(plainDrop.profile.isAnchored)
        let tag = AnchorSync.merge(local: down, remote: record(sequence: 7, anchored: false, origin: .tagScan), now: noon)
        #expect(!tag.profile.isAnchored)
        #expect(tag.profile.anchoredAt == nil)
        #expect(tag.profile.until == nil)
        #expect(tag.profile.sequence == 7)
    }

    @Test("a remote until is judged by this device's own clock")
    func untilByTheLocalClock() {
        let sixPM = at(8, 18, 0)
        let early = AnchorSync.merge(local: local(anchored: false), remote: record(sequence: 4, anchored: true, until: sixPM), now: noon)
        #expect(early.profile.isAnchored)
        #expect(early.profile.until == sixPM)
        #expect(early.profile.isHolding(at: at(8, 17, 59)))
        #expect(!early.profile.isHolding(at: sixPM))
        let late = AnchorSync.merge(local: local(anchored: false), remote: record(sequence: 4, anchored: true, until: sixPM), now: at(8, 19, 0))
        #expect(!late.profile.isAnchored)
        #expect(late.profile.sequence == 4)
    }

    @Test("a drop over an anchor already down can only lengthen the hold")
    func onlyTightens() {
        let sixPM = at(8, 18, 0)
        let ninePM = at(8, 21, 0)
        let tagOnly = AnchorSync.merge(local: local(anchored: true), remote: record(sequence: 4, anchored: true, until: sixPM), now: noon)
        #expect(tagOnly.profile.until == nil)
        #expect(tagOnly.profile.isAnchored)
        let widened = AnchorSync.merge(local: local(anchored: true, until: sixPM), remote: record(sequence: 4, anchored: true), now: noon)
        #expect(widened.profile.until == nil)
        let later = AnchorSync.merge(local: local(anchored: true, until: sixPM), remote: record(sequence: 4, anchored: true, until: ninePM), now: noon)
        #expect(later.profile.until == ninePM)
        let same = AnchorSync.merge(local: local(anchored: true, until: sixPM), remote: record(sequence: 4, anchored: true, until: sixPM), now: noon)
        #expect(same.profile.until == sixPM)
        #expect(same.profile.anchoredAt == at(8, 9, 0))
    }

    @Test("a timed anchor that has expired here is dropped again by a newer drop")
    func expiredHereDropsAgain() {
        let expired = local(anchored: true, until: at(8, 11, 0))
        #expect(!expired.isHolding(at: noon))
        let merged = AnchorSync.merge(local: expired, remote: record(sequence: 4, anchored: true), now: noon)
        #expect(merged.profile.isHolding(at: noon))
        #expect(merged.profile.until == nil)
        #expect(merged.profile.anchoredAt == at(8, 11, 0))
    }

    @Test("the record round-trips as JSON")
    func roundTrip() throws {
        let record = record(sequence: 9, anchored: true, until: at(8, 18, 0), platform: .mac, origin: .drop)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(AnchorRecord.self, from: try encoder.encode(record))
        #expect(back == record)
    }
}

@Suite("Anchor sync: the Mac's drop")
struct AnchorSyncMacDropTests {
    let noon = at(8, 12, 0)

    @Test("the Mac drops only with something to hold, iCloud, and a phone that has been heard from")
    func refusals() {
        var config = makeConfig([])
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: true) == .noList)
        config.anchor.kinds = [.macApp(bundleID: "com.google.Chrome")]
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: false, cloudAvailable: true) == .noPhone)
        #expect(!config.anchor.isAnchored)
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: true) == nil)
        #expect(config.anchor.isAnchored)
        #expect(config.anchor.anchoredAt == noon)
        #expect(config.anchor.until == nil)
        #expect(config.anchor.sequence == 1)
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: true) == .alreadyAnchored)
        var everything = makeConfig([])
        everything.anchor.scope = .everythingExcept
        #expect(AnchorSync.macDrop(&everything, now: noon, hasKey: true, cloudAvailable: true) == nil)
    }

    // The latch is set once and never cleared, so a Mac signed out after its first sync can't
    // take a drop that nothing could then lift.
    @Test("a Mac signed out of iCloud refuses to drop, however many phones it has heard from")
    func refusesWithoutCloud() {
        var config = makeConfig([])
        config.anchor.kinds = [.macApp(bundleID: "com.google.Chrome")]
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: false) == .noCloud)
        #expect(!config.anchor.isAnchored)
        #expect(config.anchor.sequence == 0)
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: false, cloudAvailable: false) == .noCloud)
        var empty = makeConfig([])
        #expect(AnchorSync.macDrop(&empty, now: noon, hasKey: true, cloudAvailable: false) == .noList)
    }

    @Test("losing iCloud does not lift an anchor already holding")
    func cutOffLeavesAHoldAlone() {
        var config = makeConfig([])
        config.anchor.kinds = [.macApp(bundleID: "com.google.Chrome")]
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: true) == nil)
        #expect(config.anchor.isHolding(at: noon))
        #expect(AnchorSync.macDrop(&config, now: noon, hasKey: true, cloudAvailable: false) == .noCloud)
        #expect(config.anchor.isHolding(at: noon))
    }

    @Test("every drop moves the sequence on, on the phone too")
    func sequenceMoves() {
        var config = makeConfig([])
        config.anchor.kinds = [.host("tiktok.com")]
        config.anchor.tags = [PairedTag(id: Data([1]), name: "Home")]
        config.anchor.sequence = 7
        #expect(Policy.drop(&config, now: noon) == nil)
        #expect(config.anchor.sequence == 8)
        var scheduled = makeConfig([])
        scheduled.anchor.kinds = [.host("tiktok.com")]
        scheduled.anchor.tags = [PairedTag(id: Data([1]), name: "Home")]
        scheduled.anchor.schedules = [AnchorSchedule(minuteOfDay: 22 * 60)]
        #expect(Policy.scheduledDrop(&scheduled, minute: 22 * 60, now: at(8, 22, 0), calendar: cal) != nil)
        #expect(scheduled.anchor.sequence == 1)
        #expect(Policy.scheduledDrop(&scheduled, minute: 22 * 60, now: at(8, 22, 1), calendar: cal) == nil)
        #expect(scheduled.anchor.sequence == 1)
    }

    @Test("the refusals have words, and the Mac's name the phone")
    func messages() {
        #expect(Policy.DropRefusal.noList.message.contains("Choose"))
        #expect(Policy.DropRefusal.noPhone.message.contains("iPhone"))
        #expect(Policy.DropRefusal.noPhone.message.contains("Drop anchor"))
        #expect(Policy.DropRefusal.noCloud.message.contains("iCloud"))
        #expect(Policy.DropRefusal.noCloud.message == AnchorSync.cutOffWarning)
    }

    @Test("the cut-off warning reads as one clean paragraph and says what to do")
    func cutOffWarningReads() {
        let warning = AnchorSync.cutOffWarning
        #expect(!warning.contains("  "))
        #expect(!warning.contains("\n"))
        #expect(warning.hasSuffix("."))
        #expect(warning.contains("this Mac"))
        #expect(warning.contains("System Settings"))
        // Stops at "cannot reach iCloud": the probe (`isAvailable`) can't actually tell a
        // signed-out account from an unusable store, so it must not claim one.
        #expect(warning.contains("cannot reach iCloud"))
        // iCloud Drive is the real switch: the key-value store rides on it and stays dark with
        // Drive off even while signed in.
        #expect(warning.contains("iCloud Drive"))
    }

    let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    @Test("an anchor stored before it had a sequence starts at zero")
    func decodesWithoutSequence() throws {
        let json = #"{"targets":[],"loosenDelayHours":24,"anchor":{"kinds":[],"isAnchored":false}}"#
        let config = try decoder.decode(Config.self, from: Data(json.utf8))
        #expect(config.anchor.sequence == 0)
    }
}

@Suite("Anchor sync: the link status")
struct AnchorLinkStatusTests {
    let noon = at(8, 12, 0)

    private func record(writer: String, platform: AnchorRecord.Platform, anchored: Bool) -> AnchorRecord {
        AnchorRecord(
            sequence: 1, isAnchored: anchored, anchoredAt: anchored ? noon : nil, until: nil,
            writer: writer, platform: platform, origin: anchored ? .drop : .tagScan, writtenAt: noon
        )
    }

    @Test("no iCloud is not linked, and says so rather than blaming the other device")
    func cutOff() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: false, record: nil, thisDevice: "mac-1", platform: .mac, lastHeard: nil
        )
        #expect(!status.isLinked)
        #expect(status.headline == "Not linked")
        #expect(status.detail(now: noon).contains("cannot reach iCloud"))
        #expect(status.detail(now: noon).contains("iPhone"))
    }

    @Test("an empty store is not a failure, and asks for the drop that would fill it")
    func nothingYet() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: true, record: nil, thisDevice: "mac-1", platform: .mac, lastHeard: nil
        )
        #expect(!status.isLinked)
        #expect(status.headline == "Nothing shared yet")
        #expect(status.detail(now: noon).contains("Drop the anchor"))
    }

    @Test("only this device's own write is not proof of a link")
    func ownWriteOnly() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: true, record: record(writer: "mac-1", platform: .mac, anchored: true),
            thisDevice: "mac-1", platform: .mac, lastHeard: nil
        )
        #expect(!status.isLinked)
        #expect(status.headline == "Waiting to hear back")
        #expect(status.detail(now: noon).contains("has not written since"))
    }

    @Test("having heard the other device once survives a write of our own")
    func ownWriteAfterHearing() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: true, record: record(writer: "mac-1", platform: .mac, anchored: true),
            thisDevice: "mac-1", platform: .mac, lastHeard: at(8, 11, 30)
        )
        #expect(status.isLinked)
        #expect(status.headline.hasPrefix("Linked · last heard"))
        #expect(status.detail(now: noon).contains("this device wrote at"))
        #expect(status.detail(now: noon).contains("was last read here at"))
        #expect(!status.detail(now: noon).contains("nothing yet to prove"))
    }

    @Test("the phone's row stops sitting at a caution after its own drop")
    func phoneOwnDropStaysLinked() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: true, record: record(writer: "phone-9", platform: .phone, anchored: true),
            thisDevice: "phone-9", platform: .phone, lastHeard: at(8, 11, 30)
        )
        #expect(status.isLinked)
        #expect(status.detail(now: noon).contains("Mac was last read here at"))
    }

    @Test("no iCloud is not linked, whatever was heard before")
    func cutOffOutranksHavingHeard() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: false, record: record(writer: "phone-9", platform: .phone, anchored: true),
            thisDevice: "mac-1", platform: .mac, lastHeard: at(8, 11, 30)
        )
        #expect(!status.isLinked)
        #expect(status.headline == "Not linked")
    }

    @Test("the other device's write is the proof, and the words come from the record")
    func linked() {
        let status = AnchorSync.LinkStatus(
            cloudAvailable: true, record: record(writer: "phone-9", platform: .phone, anchored: true),
            thisDevice: "mac-1", platform: .mac, lastHeard: noon
        )
        #expect(status.isLinked)
        #expect(status.headline == "Linked")
        #expect(status.detail(now: noon).contains("iPhone wrote a drop"))
        #expect(status.detail(now: noon).contains("Last read here"))
        let released = AnchorSync.LinkStatus(
            cloudAvailable: true, record: record(writer: "phone-9", platform: .phone, anchored: false),
            thisDevice: "mac-1", platform: .phone, lastHeard: nil
        )
        #expect(released.detail(now: noon).contains("Mac wrote a release"))
    }
}
