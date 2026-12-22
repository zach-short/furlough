import Combine
import FamilyControls
import Foundation
import ManagedSettings
import Observation
import UIKit
import UserNotifications
import WidgetKit

enum ProposalResult: Equatable {
    case appliedNow
    case scheduled(Date)
    case unchanged

    var message: String {
        switch self {
        case .appliedNow: "Applied immediately."
        case .scheduled(let date): "This loosens your rules, so it takes effect \(date.formatted(date: .abbreviated, time: .shortened))."
        case .unchanged: "Nothing changed."
        }
    }
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var authorization = AuthorizationCenter.shared.authorizationStatus
    var state = SharedStore.load()
    var lastError: String?
    var notice: String?
    var notificationsGranted: Bool?
    let isAppGroupAvailable = SharedStore.isAppGroupAvailable
    private let scanner = TagScanner()
    @ObservationIgnored private(set) var lastTagScanAt: Date?
    @ObservationIgnored private var wantsWeighAnchor = false
    /// FamilyControls briefly reports "not determined" right after a cold start; this remembers
    /// the last real answer so the launch screen doesn't flash onboarding. In app defaults, not
    /// the App Group, since it tracks what iOS said, not what's blocked.
    let wasAuthorized = UserDefaults.standard.bool(forKey: AppModel.wasAuthorizedKey)
    private static let wasAuthorizedKey = "furlough.wasAuthorized"
    private var companionDismissed = Set(UserDefaults.standard.stringArray(forKey: AppModel.companionDismissedKey) ?? [])
    private static let companionDismissedKey = "furlough.companionDismissed"
    private(set) var hasSeenUsageStep = UserDefaults.standard.bool(forKey: AppModel.usageStepKey)
    private static let usageStepKey = "furlough.sawUsageStep"
    private(set) var mutedNotifications = NotificationPreferences.muted
    var weeklyDigest: Bool { !mutedNotifications.contains(.weeklyDigest) }
    private(set) var hasSeenTagPlacement = UserDefaults.standard.bool(forKey: AppModel.tagPlacementKey)
    private static let tagPlacementKey = "furlough.sawTagPlacement"
    var placingTagID: Data?
    var placingTagName: String? {
        placingTagID.flatMap { state.config.anchor.tag(matching: $0)?.name }
    }
    private(set) var startHalf = AppModel.storedStartHalf
    private static let startHalfKey = "furlough.startHalf"
    private static var storedStartHalf: Half {
        UserDefaults.standard.string(forKey: startHalfKey).flatMap(Half.init(rawValue:)) ?? .rules
    }
    private(set) var wantsBothHalves = UserDefaults.standard.bool(forKey: AppModel.bothHalvesKey)
    private static let bothHalvesKey = "furlough.bothHalves"
    private(set) var anchorPageAdds = AppModel.storedAnchorPageAdds
    private static let anchorPageAddsKey = "furlough.anchorPageAdds"
    private static var storedAnchorPageAdds: Half {
        UserDefaults.standard.string(forKey: anchorPageAddsKey).flatMap(Half.init(rawValue:)) ?? .anchor
    }
    private(set) var autoArmsReader = UserDefaults.standard.bool(forKey: AppModel.autoArmsReaderKey)
    private static let autoArmsReaderKey = "furlough.autoArmsReader"
    private(set) var requiresTagToAnchor = AppModel.storedRequiresTagToAnchor
    private static let requiresTagToAnchorKey = "furlough.requiresTagToAnchor"
    private static var storedRequiresTagToAnchor: Bool {
        UserDefaults.standard.object(forKey: requiresTagToAnchorKey) as? Bool ?? true
    }
    private(set) var anchorHaptics = AppModel.storedAnchorHaptics
    private static let anchorHapticsKey = "furlough.anchorHaptics"
    private static var storedAnchorHaptics: Bool {
        UserDefaults.standard.object(forKey: anchorHapticsKey) as? Bool ?? true
    }
    private(set) var finishedGuides = AppModel.storedFinishedGuides
    private static let finishedGuidesKey = "furlough.finishedGuides"
    private static var storedFinishedGuides: Set<Half> {
        Set((UserDefaults.standard.stringArray(forKey: finishedGuidesKey) ?? []).compactMap(Half.init(rawValue:)))
    }
    #if DEBUG || TESTING_TOOLS
    private(set) var restartsOnboarding = UserDefaults.standard.bool(forKey: AppModel.restartsOnboardingKey)
    private static let restartsOnboardingKey = "furlough.testing.restartOnboarding"
    #endif

    var isAuthorized: Bool {
        switch authorization {
        case .approved: true
        case .notDetermined, .denied: false
        default: true // approvedWithDataAccess (iOS 26.4+) and any future approved variants
        }
    }

    var diagnostics: Diagnostics {
        Diagnostics.summary(
            Diagnostics.Reading(
                screenTimeAllowed: isAuthorized,
                appGroupAvailable: isAppGroupAvailable,
                notificationsAllowed: notificationsGranted,
                registrationError: state.runtime.registrationError
            )
        )
    }

    var showsOnboarding: Bool {
        #if DEBUG || TESTING_TOOLS
        if restartsOnboarding { return true }
        #endif
        return !isAuthorized
    }

    private(set) var showsUsageStep = false

    private func considerUsageStep() {
        guard !hasSeenUsageStep, isAuthorized, UsageReader.hasDataAccess(authorization) else { return }
        guard state.config.targets.isEmpty else { return }
        showsUsageStep = true
    }

    func chooseStart(half: Half, both: Bool) {
        UserDefaults.standard.set(half.rawValue, forKey: Self.startHalfKey)
        UserDefaults.standard.set(both, forKey: Self.bothHalvesKey)
        startHalf = half
        wantsBothHalves = both
    }

    func setStartHalf(_ half: Half) {
        guard half != startHalf else { return }
        chooseStart(half: half, both: wantsBothHalves)
    }

    func setAnchorPageAdds(_ half: Half) {
        guard half != anchorPageAdds else { return }
        UserDefaults.standard.set(half.rawValue, forKey: Self.anchorPageAddsKey)
        anchorPageAdds = half
    }

    func setAutoArmsReader(_ on: Bool) {
        guard on != autoArmsReader else { return }
        UserDefaults.standard.set(on, forKey: Self.autoArmsReaderKey)
        autoArmsReader = on
    }

    func setRequiresTagToAnchor(_ on: Bool) {
        guard on != requiresTagToAnchor else { return }
        UserDefaults.standard.set(on, forKey: Self.requiresTagToAnchorKey)
        requiresTagToAnchor = on
    }

    func setAnchorHaptics(_ on: Bool) {
        guard on != anchorHaptics else { return }
        UserDefaults.standard.set(on, forKey: Self.anchorHapticsKey)
        anchorHaptics = on
    }

    func addDestination(on half: Half) -> Half {
        half == .rules ? .rules : anchorPageAdds
    }

    func finishGuide(_ half: Half) {
        guard !finishedGuides.contains(half) else { return }
        write(finishedGuides: finishedGuides.union([half]))
    }

    func restartGuides() {
        guard !finishedGuides.isEmpty else { return }
        write(finishedGuides: [])
    }

    private func seedFinishedGuides() {
        guard UserDefaults.standard.object(forKey: Self.finishedGuidesKey) == nil else { return }
        var seeded: Set<Half> = []
        let config = state.config
        if config.targets.contains(where: { $0.rule != nil }) { seeded.insert(.rules) }
        if config.anchor.isPaired, config.anchor.hasSomethingToHold { seeded.insert(.anchor) }
        write(finishedGuides: seeded)
    }

    private func write(finishedGuides halves: Set<Half>) {
        UserDefaults.standard.set(halves.map(\.rawValue).sorted(), forKey: Self.finishedGuidesKey)
        finishedGuides = halves
    }

    func finishUsageStep() {
        UserDefaults.standard.set(true, forKey: Self.usageStepKey)
        hasSeenUsageStep = true
        showsUsageStep = false
    }

    // MARK: What a usage card's press writes

    struct UsageApply: Equatable {
        var targetID: UUID?
        var heldKinds: [TargetKind] = []
        var fresh = false
        var message = ""
        var waiting = false
    }

    struct UsageRefusal: Error {
        var reason: String
    }

    func applyUsage(
        rule: Rule,
        to kind: TargetKind,
        named name: String,
        writesRule: Bool,
        holds: Bool
    ) -> Result<UsageApply, UsageRefusal> {
        var done = UsageApply()
        if writesRule {
            var fresh = false
            if state.config.target(kind: kind) == nil {
                var picked = pickerSelection
                switch kind {
                case .application(let token): picked.applicationTokens.insert(token)
                case .webDomain(let token): picked.webDomainTokens.insert(token)
                case .category, .host: break
                }
                _ = applyPicker(picked)
                reload()
                fresh = true
            }
            guard let target = state.config.targets.first(where: { $0.kind == kind }) else {
                return .failure(UsageRefusal(reason: "Could not add \(name)."))
            }
            let outcome = apply(rule: rule, nickname: target.nickname, for: target.id, andTo: [])
            done.targetID = target.id
            done.fresh = fresh
            done.waiting = outcome.scheduled > 0
            done.message = outcome.message
        }
        if holds {
            let doors = state.config.target(kind: kind)?.kinds ?? [kind]
            guard hold(doors) else {
                return .failure(UsageRefusal(reason: "The Anchor cannot take anything in while it is down."))
            }
            done.heldKinds = doors
            let held = "On the Anchor's list: out of reach the moment you drop it."
            done.message = done.message.isEmpty ? held : "\(done.message)\n\n\(held)"
        }
        return .success(done)
    }

    struct UsageOwed {
        var key: String
        var name: String
        var rule: Rule
        var writesRule: Bool
        var holds: Bool
    }

    private static let usageFinishAttempts = 3

    func finishUsageInBackground(_ owed: [UsageOwed]) {
        guard #available(iOS 26.4, *), !owed.isEmpty else { return }
        SharedStore.log("usage: \(owed.count) press(es) still owed when the step closed; finishing in the background")
        Task {
            var found: [String: TargetKind] = [:]
            for attempt in 1...Self.usageFinishAttempts {
                found = (try? await UsageReader.kinds(forKeys: owed.map(\.key), within: UsageReader.patience)) ?? [:]
                if !found.isEmpty || attempt == Self.usageFinishAttempts { break }
                try? await Task.sleep(for: .seconds(1))
            }
            var missed: [String] = []
            for one in owed {
                guard let kind = found[one.key] else {
                    missed.append(one.name)
                    continue
                }
                switch applyUsage(rule: one.rule, to: kind, named: one.name, writesRule: one.writesRule, holds: one.holds) {
                case .success:
                    SharedStore.log("usage: finished \(one.name) in the background")
                case .failure(let refusal):
                    missed.append(one.name)
                    SharedStore.log("usage: could not finish \(one.name) in the background: \(refusal.reason)")
                }
            }
            guard !missed.isEmpty else { return }
            SharedStore.log("usage: \(missed.count) press(es) left to finish in the background never landed")
            let list = missed.formatted(.list(type: .and))
            lastError = missed.count == 1
                ? "Furlough could not finish \(list). Screen Time never handed the app over, so nothing was written for it. You can try again from Settings › Where the time goes."
                : "Furlough could not finish \(list). Screen Time never handed those apps over, so nothing was written for them. You can try again from Settings › Where the time goes."
        }
    }

    // MARK: Lifecycle

    func activate() {
        observeChanges()
        observeCloud()
        AnchorCloud.synchronize()
        refreshCloudAvailability(reason: "activate")
        // iPad has no tag reader; the signed record must say so or a Mac would treat it as able
        // to release the anchor.
        AnchorSync.notePlatform(isPad: UIDevice.current.userInterfaceIdiom == .pad)
        DeviceLink.decideGrandfathering(now: state.now)
        note(AuthorizationCenter.shared.authorizationStatus)
        reload()
        applyRemoteAnchor(reason: "activate")
        settleLink(reason: "activate")
        seedFinishedGuides()
        considerUsageStep()
        Task { await refreshNotificationStatus() }
        Task {
            await nameUnnamedTargets()
            await nameAnchoredKinds()
            await anchorArrivalsFromTheTables()
        }
        // Must run before the authorization guard: lifting the anchor via tag scan must work
        // even before FamilyControls has answered.
        weighAnchorIfInFront()
        guard isAuthorized else { return }
        enforce(reason: "app active")
    }

    @ObservationIgnored private var observesChanges = false

    private func observeChanges() {
        guard !observesChanges else { return }
        observesChanges = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in Task { @MainActor in AppModel.shared.changedElsewhere() } },
            SharedStore.changeNotification as CFString,
            nil,
            .deliverImmediately
        )
    }

    /// Only the app registers DeviceActivity, so any external write (widget drop, monitor)
    /// needs a fresh enforce even though shields may already be applied.
    func changedElsewhere() {
        let before = state
        reload()
        guard state != before, isAuthorized else { return }
        enforce(reason: "changed elsewhere")
        settleLink(reason: "changed elsewhere")
    }

    /// FamilyControls reports "not determined" right after cold start; the real answer arrives
    /// here shortly after — enforce then if `activate()` couldn't. It does the same thing
    /// mid-session too, whenever something (the usage page, on iOS 26.4+) touches the
    /// data-access-eligible APIs: `FamilyControlsAgent` resets status and expects a fresh
    /// `requestAuthorization` to settle it back onto `approved`/`approvedWithDataAccess` — see
    /// [[ios-26-4-screen-time-data-access]]. Left alone that reset reads as a revoke and drops
    /// an already-authorized session onto the onboarding screen until the user re-requests
    /// access by hand; settling it here does the same re-request silently instead. Guarded off
    /// during a testing reset, which revokes access on purpose and wants onboarding to stick.
    func observeAuthorization() async {
        for await status in AuthorizationCenter.shared.$authorizationStatus.values {
            let hadAccess = isAuthorized
            if status == .notDetermined, hadAccess, !isRevokingForReset {
                await requestAuthorization()
                continue
            }
            note(status)
            if isAuthorized, !hadAccess { enforce(reason: "authorized") }
        }
    }

    private var isRevokingForReset: Bool {
        #if DEBUG || TESTING_TOOLS
        restartsOnboarding
        #else
        false
        #endif
    }

    private func note(_ status: AuthorizationStatus) {
        authorization = status
        if isAuthorized {
            UserDefaults.standard.set(true, forKey: AppModel.wasAuthorizedKey)
        } else if status == .denied {
            UserDefaults.standard.set(false, forKey: AppModel.wasAuthorizedKey)
        }
        considerUsageStep()
    }

    func requestAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            lastError = nil
        } catch {
            lastError = "Screen Time access failed: \(error.localizedDescription)"
        }
        note(AuthorizationCenter.shared.authorizationStatus)
        if isAuthorized {
            #if DEBUG || TESTING_TOOLS
            finishOnboardingRestart()
            #endif
            startTrialIfNeeded()
            enforce(reason: "authorized")
        }
    }

    private func startTrialIfNeeded() {
        var current = SharedStore.load()
        guard Forgiveness.startTrial(&current.config, now: current.now) else { return }
        SharedStore.save(current)
        SharedStore.log("first week started; loosenings wait \(Furlough.trialDelayHours) h until it ends")
    }

    func undo(for id: UUID) -> RuleUndo? {
        guard let target = state.config.target(id: id) else { return nil }
        return Forgiveness.undo(for: target, at: clock.now)
    }

    @discardableResult
    func undoRule(for id: UUID) -> Bool {
        var current = SharedStore.load()
        let name = current.config.target(id: id)?.displayName ?? "a target"
        guard Forgiveness.revert(targetID: id, in: &current, now: current.now) else { return false }
        SharedStore.save(current)
        SharedStore.log("undid the last rule change for \(name)")
        enforce(reason: "undo")
        return true
    }

    func setNotification(_ kind: NotificationKind, on: Bool) {
        guard NotificationPreferences.isOn(kind) != on else { return }
        NotificationPreferences.set(kind, on: on)
        mutedNotifications = NotificationPreferences.muted
        SharedStore.log("notification \(kind.rawValue) \(on ? "on" : "off")")
        let current = SharedStore.load()
        let clock = current.clock()
        PendingNotifications.sync(
            state: current, now: clock.now, drift: clock.drift, muted: mutedNotifications
        )
    }

    func setWeeklyDigest(_ on: Bool) { setNotification(.weeklyDigest, on: on) }

    func requestNotifications() async {
        do {
            notificationsGranted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            notificationsGranted = false
        }
    }

    func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsGranted = settings.authorizationStatus == .authorized
    }

    func reload() {
        state = SharedStore.load()
    }

    var clock: Clock.Reading { state.clock() }

    func enforce(reason: String) {
        var current = SharedStore.load()
        let clock = current.clock()
        if !clock.isTrusted {
            let direction = clock.drift > 0 ? "ahead" : "behind"
            SharedStore.log("device clock is \(Clock.describe(clock.drift)) \(direction); running on Furlough's own time")
        }
        if Policy.applyDuePending(&current, now: clock.now) {
            SharedStore.log("applied due pending changes (\(reason))")
        }
        // Must run before registration or an expired timed anchor's wake gets re-registered.
        if Policy.liftExpiredAnchor(&current.config, now: clock.now) {
            SharedStore.log("a timed anchor's time had passed; lifted it (\(reason))")
        }
        do {
            try Monitoring.register(state: current)
            current.runtime.lastRegistration = .now
            current.runtime.registrationError = nil
        } catch {
            current.runtime.registrationError = error.localizedDescription
            SharedStore.log("registration failed: \(error.localizedDescription)")
            lastError = "Could not schedule monitoring: \(error.localizedDescription)"
        }
        SharedStore.save(current)
        ShieldReconciler.reconcile(reason: reason)
        PendingNotifications.sync(state: current, now: clock.now, drift: clock.drift, muted: mutedNotifications)
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadControls(ofKind: Furlough.anchorControlKind)
        reload()
        LiveActivityManager.sync(state: state)
    }

    // MARK: Picker

    var pickerSelection: FamilyActivitySelection {
        var selection = FamilyActivitySelection(includeEntireCategory: true)
        for kind in state.config.targets.flatMap(\.kinds) {
            switch kind {
            case .application(let token): selection.applicationTokens.insert(token)
            case .webDomain(let token): selection.webDomainTokens.insert(token)
            case .category(let token): selection.categoryTokens.insert(token)
            case .host: break
            }
        }
        return selection
    }

    struct PickerOutcome: Equatable {
        var added = 0
        var removalsScheduled = 0
        var effectiveAt: Date?

        var message: String {
            var lines: [String] = []
            if added > 0 {
                lines.append("\(added) added. Set a schedule for each one; nothing is enforced until you do.")
            }
            if removalsScheduled > 0, let effectiveAt {
                lines.append("\(removalsScheduled) removal(s) take effect by \(effectiveAt.formatted(date: .abbreviated, time: .shortened)). Cancel them from the pending list if you change your mind.")
            }
            return lines.joined(separator: "\n\n")
        }
    }

    func applyPicker(_ selection: FamilyActivitySelection) -> PickerOutcome {
        var current = SharedStore.load()
        var outcome = PickerOutcome()
        let existing = Set(current.config.targets.flatMap(\.kinds))

        for token in selection.applicationTokens where !existing.contains(.application(token)) {
            current.config.targets.append(Target(kind: .application(token)))
            outcome.added += 1
        }
        for token in selection.webDomainTokens where !existing.contains(.webDomain(token)) {
            current.config.targets.append(Target(kind: .webDomain(token)))
            outcome.added += 1
        }
        for token in selection.categoryTokens where !existing.contains(.category(token)) {
            current.config.targets.append(Target(kind: .category(token), rule: .alwaysBlocked))
            outcome.added += 1
        }

        var selected = Set<TargetKind>()
        selected.formUnion(selection.applicationTokens.map(TargetKind.application))
        selected.formUnion(selection.webDomainTokens.map(TargetKind.webDomain))
        selected.formUnion(selection.categoryTokens.map(TargetKind.category))

        for target in current.config.targets where Policy.picker(removes: target, selected: selected) {
            if target.rule == nil {
                current.config.targets.removeAll { $0.id == target.id }
                continue
            }
            let alreadyPending = current.pending.contains { $0.kind == .removeTarget(targetID: target.id) }
            guard !alreadyPending else { continue }
            let effectiveAt = current.now.addingTimeInterval(current.config.delay(for: target))
            Record.queue(PendingChange(kind: .removeTarget(targetID: target.id), effectiveAt: effectiveAt), in: &current, now: current.now)
            outcome.removalsScheduled += 1
            outcome.effectiveAt = max(effectiveAt, outcome.effectiveAt ?? effectiveAt)
        }

        SharedStore.save(current)
        SharedStore.log("picker: added \(outcome.added), removals scheduled \(outcome.removalsScheduled)")
        enforce(reason: "picker")
        let added = current.config.targets.filter { !existing.contains($0.kind) }.map(\.id)
        LinkFlow.noteAdded(added, half: .rules, config: current.config)
        if outcome.added > 0 { Task { await nameUnnamedTargets() } }
        return outcome
    }

    static let undoWindow: TimeInterval = 30 * 60

    func undoFreshTarget(_ id: UUID) -> Bool {
        var current = SharedStore.load()
        guard let target = current.config.targets.first(where: { $0.id == id }),
              current.now.timeIntervalSince(target.addedAt) <= Self.undoWindow
        else { return false }
        current.config.targets.removeAll { $0.id == id }
        current.pending.removeAll { $0.targetID == id }
        SharedStore.save(current)
        SharedStore.log("usage flow took back \(target.displayName), added \(Int(current.now.timeIntervalSince(target.addedAt))) s ago")
        enforce(reason: "usage undo")
        return true
    }

    // MARK: The app half, beside a website

    enum CompanionAddOutcome: Equatable {
        case none
        case added(count: Int, inheritedRule: Bool)

        var message: String? {
            guard case .added(let count, let inherited) = self else { return nil }
            let extras = count > 1 ? " The other \(count - 1) got \(count == 2 ? "a row" : "rows") of \(count == 2 ? "its" : "their") own, on the same hours." : ""
            return inherited
                ? "One row now, on one schedule and one budget.\(extras)"
                : "One row now. Give it hours and both halves follow; nothing is blocked until you do.\(extras)"
        }
    }

    @discardableResult
    func addCompanionApps(_ selection: FamilyActivitySelection, for request: AddRequest.Companion) -> CompanionAddOutcome {
        var current = SharedStore.load()
        let existing = Set(current.config.targets.flatMap(\.kinds))
        let tokens = selection.applicationTokens.filter { !existing.contains(.application($0)) }
        guard !tokens.isEmpty,
              let index = current.config.targets.firstIndex(where: { $0.id == request.targetID })
        else { return .none }
        let inherited = current.config.targets[index].rule

        let site = current.config.targets[index].kinds
        let face = tokens.first!
        current.config.targets[index].kind = .application(face)
        current.config.targets[index].also = site
        if !request.title.isEmpty, tokens.count == 1 {
            current.config.targets[index].systemName = request.title
        }
        for token in tokens.dropFirst() {
            current.config.targets.append(Target(kind: .application(token), rule: inherited))
        }
        SharedStore.save(current)
        SharedStore.log("linked an app onto \(current.config.targets[index].displayName), plus \(tokens.count - 1) other(s)")
        enforce(reason: "add companion app")
        return .added(count: tokens.count, inheritedRule: inherited != nil)
    }

    // MARK: Sites by name

    enum AddHostOutcome: Equatable {
        case added(String)
        case already(String)
        case unreadable
    }

    @discardableResult
    func addHost(_ raw: String) -> AddHostOutcome {
        guard let host = Hosts.normalize(raw) else { return .unreadable }
        if let existing = SharedStore.load().config.target(host: host) { return .already(existing.displayName) }
        addHosts([host])
        return .added(host)
    }

    @discardableResult
    func addHosts(_ raw: [String]) -> [Target] {
        var current = SharedStore.load()
        var added: [Target] = []
        for one in raw {
            guard let host = Hosts.normalize(one), current.config.target(host: host) == nil else { continue }
            let target = Target(kind: .host(host))
            current.config.targets.append(target)
            added.append(target)
        }
        guard !added.isEmpty else { return [] }
        SharedStore.save(current)
        SharedStore.log("added site(s) by name: \(added.map(\.host).joined(separator: ", "))")
        enforce(reason: "add sites by name")
        LinkFlow.noteAdded(added.map(\.id), half: .rules, config: current.config)
        settleLink(reason: "add sites by name")
        return added
    }

    // MARK: Importing a setup

    func openSetup(fileAt url: URL) -> Result<ConfigExport, ConfigImport.Refusal> {
        do {
            return .success(try ConfigImport.read(contentsOf: url))
        } catch {
            SharedStore.log("import refused: \(error)")
            return .failure(error)
        }
    }

    func plan(_ export: ConfigExport, matches: [ImportMatch]) -> ImportPlan {
        let current = SharedStore.load()
        var plan = ConfigImport.plan(export, matches: matches, state: current, now: current.now)
        plan.limitReason = ActivityLimit.reason(applying: plan, in: current)
        return plan
    }

    func applyImport(_ plan: ImportPlan) -> String {
        SharedStore.mutate { state in
            let now = state.now
            ConfigImport.apply(plan, to: &state, now: now)
        }
        SharedStore.log("imported a setup: \(plan.added.count) new, \(plan.immediate.count) now, \(plan.queued.count) queued, \(plan.skipped.count) not used")
        enforce(reason: "import")
        return plan.confirmation
    }

    // MARK: The other half

    func companion(for target: Target) -> Companions.Half? {
        guard !companionDismissed.contains(target.id.uuidString) else { return nil }
        // Checking "does it cover a site" is cheaper than "which site" — a linked site half may
        guard !(target.coversApp && target.coversSite) else { return nil }
        switch target.kind {
        case .application:
            guard state.config.link.companionSite != .never, let name = learnedName(of: target) else { return nil }
            let hosts = Companions.missingHosts(forAppNamed: name, knownHosts: learnedNames(ofHosts: true))
            return hosts.isEmpty ? nil : .sites(hosts)
        case .webDomain:
            guard let name = learnedName(of: target) else { return nil }
            return Companions.missingApp(forHost: name, knownAppNames: learnedNames(ofHosts: false)).map(Companions.Half.app)
        case .category:
            return nil
        case .host(let host):
            return Companions.missingApp(forHost: host, knownAppNames: learnedNames(ofHosts: false)).map(Companions.Half.app)
        }
    }

    // MARK: Linking the two halves

    enum LinkOutcome: Equatable {
        case none
        case linked(name: String, added: [String])
        case merged(name: String, gone: String)

        var message: String? {
            switch self {
            case .none:
                nil
            case .linked(let name, let added):
                "\(UtilityText.list(added)) \(added.count == 1 ? "is" : "are") part of \(name) now. One row, one schedule, one budget."
            case .merged(let name, let gone):
                "\(gone) is part of \(name) now. Its own row is gone, and the two share one schedule and one budget."
            }
        }
    }

    @discardableResult
    func linkHosts(_ raw: [String], to id: UUID) -> LinkOutcome {
        var current = SharedStore.load()
        guard let index = current.config.targets.firstIndex(where: { $0.id == id }) else { return .none }
        var added: [String] = []
        for one in raw {
            guard let host = Hosts.normalize(one), current.config.target(host: host) == nil else { continue }
            current.config.targets[index].also = (current.config.targets[index].also ?? []) + [.host(host)]
            added.append(host)
        }
        guard !added.isEmpty else { return .none }
        let name = current.config.targets[index].displayName
        SharedStore.save(current)
        SharedStore.log("linked \(added.joined(separator: ", ")) to \(name)")
        enforce(reason: "link site")
        return .linked(name: name, added: added)
    }

    @discardableResult
    func merge(_ absorbed: UUID, into keeping: UUID) -> LinkOutcome {
        var current = SharedStore.load()
        guard absorbed != keeping,
              let a = current.config.target(id: keeping),
              let b = current.config.target(id: absorbed),
              let index = current.config.targets.firstIndex(where: { $0.id == keeping })
        else { return .none }
        let gone = b.displayName
        let faceIsApp = a.coversApp || !b.coversApp
        current.config.targets[index].kind = faceIsApp ? a.kind : b.kind
        let face = current.config.targets[index].kind
        var seen: Set<TargetKind> = [face]
        let others = (faceIsApp ? (a.also ?? []) + b.kinds : (b.also ?? []) + a.kinds)
            .filter { seen.insert($0).inserted }
        current.config.targets[index].also = others.isEmpty ? nil : others
        current.config.targets[index].rule = Self.budgeted(
            Self.tighter(a.rule, b.rule),
            counted: current.config.targets[index].isCounted
        )
        if !faceIsApp {
            current.config.targets[index].systemName = b.systemName
            if current.config.targets[index].nickname.isEmpty { current.config.targets[index].nickname = b.nickname }
        }
        current.config.targets[index].utilityLevel = Self.slower(a.utilityLevel, b.utilityLevel)
        let name = current.config.targets[index].displayName
        current.config.targets.removeAll { $0.id == absorbed }
        current.pending.removeAll { $0.targetID == absorbed }
        SharedStore.save(current)
        SharedStore.log("merged \(gone) into \(name)")
        enforce(reason: "merge halves")
        return .merged(name: name, gone: gone)
    }

    private static func tighter(_ a: Rule?, _ b: Rule?) -> Rule? {
        guard let a else { return b }
        guard let b else { return a }
        return a.isTighterOrEqual(to: b) ? a : b
    }

    private static func budgeted(_ rule: Rule?, counted: Bool) -> Rule? {
        guard counted, var rule, (1...7).allSatisfy({ rule.limit(on: $0) == nil }), rule.isEverAllowed
        else { return rule }
        rule.dailyBudgetMinutes = Furlough.defaultBudgetMinutes
        rule.budgetByWeekday = nil
        return rule
    }

    private static func slower(_ a: Utility?, _ b: Utility?) -> Utility? {
        guard let a else { return b }
        guard let b else { return a }
        return a.delayMultiplier >= b.delayMultiplier ? a : b
    }

    func mergeable(with target: Target) -> [Target] {
        guard !(target.coversApp && target.coversSite) else { return [] }
        guard let pair = pairOf(target) else { return [] }
        return state.config.targets.filter { other in
            guard other.id != target.id, !(other.coversApp && other.coversSite) else { return false }
            guard (target.coversApp && other.coversSite) || (target.coversSite && other.coversApp) else { return false }
            return pairOf(other) == pair
        }
    }

    private func pairOf(_ target: Target) -> Companions.Pair? {
        for host in target.hosts {
            if let pair = Companions.pair(forHost: host) { return pair }
        }
        guard let name = learnedName(of: target) ?? (target.nickname.isEmpty ? nil : target.nickname) else { return nil }
        return Companions.pair(forHost: name) ?? Companions.pair(forBundleID: "", name: name)
    }

    func unlink(_ kind: TargetKind, from id: UUID) -> ProposalResult {
        var current = SharedStore.load()
        guard let target = current.config.target(id: id), target.covers(kind), target.kind != kind else { return .unchanged }
        let already = current.pending.contains { $0.kind == .unlink(targetID: id, kind: kind) }
        guard !already else { return .unchanged }
        let effectiveAt = current.now.addingTimeInterval(current.config.delay(for: target))
        Record.queue(PendingChange(kind: .unlink(targetID: id, kind: kind), effectiveAt: effectiveAt), in: &current, now: current.now)
        SharedStore.save(current)
        SharedStore.log("queued unlinking a half of \(target.displayName)")
        enforce(reason: "unlink")
        return .scheduled(effectiveAt)
    }

    private func learnedName(of target: Target) -> String? {
        guard let name = target.systemName, !name.isEmpty else { return nil }
        return name
    }

    // MARK: Naming what the shield has not covered yet

    func nameUnnamedTargets() async {
        guard #available(iOS 26.4, *), UsageReader.hasDataAccess else { return }
        let unnamed = state.config.targets.filter { learnedName(of: $0) == nil }
        guard !unnamed.isEmpty else { return }
        let identities: [TargetKind: String]
        do {
            identities = try await UsageReader.identities()
        } catch {
            return
        }
        var learned = 0
        for target in unnamed {
            guard let key = identities[target.kind], let name = Self.nameFromTables(key) else { continue }
            if SharedStore.learnName(name, for: target.id) { learned += 1 }
        }
        guard learned > 0 else { return }
        SharedStore.log("named \(learned) target(s) from the tables")
        reload()
        settleLink(reason: "named from the tables")
    }

    func nameAnchoredKinds() async {
        guard #available(iOS 26.4, *), UsageReader.hasDataAccess else { return }
        let held = state.config.anchor.kinds
        guard !state.config.anchor.anchorsEverything else { return }
        let known = SharedStore.anchorNames()
        let unnamed = held.filter { state.config.target(kind: $0) == nil && known[$0] == nil }
        guard !unnamed.isEmpty else { return }
        let identities: [TargetKind: String]
        do {
            identities = try await UsageReader.identities()
        } catch {
            return
        }
        var learned = 0
        for kind in unnamed {
            guard let key = identities[kind], let name = Self.nameFromTables(key) else { continue }
            if SharedStore.learnAnchorName(name, for: kind) { learned += 1 }
        }
        guard learned > 0 else { return }
        SharedStore.log("named \(learned) anchored item(s) from the tables")
        settleLink(reason: "anchor named from the tables")
    }

    func anchorArrivalsFromTheTables() async {
        guard #available(iOS 26.4, *), UsageReader.hasDataAccess else { return }
        let owed = LinkFlow.anchorOwed
        guard !owed.isEmpty else { return }
        let anchor = state.config.anchor
        guard !anchor.isHolding(at: state.now), !anchor.anchorsEverything else { return }
        let found = (try? await UsageReader.kinds(forKeys: owed, within: UsageReader.patience)) ?? [:]
        guard !found.isEmpty else { return }
        var current = SharedStore.load()
        guard !current.config.anchor.isHolding(at: current.now), !current.config.anchor.anchorsEverything else { return }
        var added = 0
        for kind in found.values where !current.config.anchor.contains(kind) {
            current.config.anchor.kinds.append(kind)
            added += 1
        }
        LinkFlow.anchorOwed = owed.filter { found[$0] == nil }
        guard added > 0 else { return }
        SharedStore.save(current)
        SharedStore.log("link: the tables found \(added) anchored app(s) another device sent; now holds \(current.config.anchor.count) item(s)")
        enforce(reason: "link arrival, anchor")
    }

    static func nameFromTables(_ key: String) -> String? {
        if key.hasPrefix("web:") { return String(key.dropFirst(4)) }
        if let pair = Companions.pair(forBundleID: key, name: "") { return pair.title }
        return AppUtility.name(forBundleID: key)
    }

    func dismissCompanion(for id: UUID) {
        companionDismissed.insert(id.uuidString)
        UserDefaults.standard.set(Array(companionDismissed), forKey: AppModel.companionDismissedKey)
    }

    private func learnedNames(ofHosts: Bool) -> [String] {
        state.config.targets.flatMap { target -> [String] in
            target.kinds.compactMap { kind in
                switch kind {
                case .webDomain: ofHosts && kind == target.kind ? target.systemName : nil
                case .application: !ofHosts && kind == target.kind ? target.systemName : nil
                case .category: nil
                case .host(let host): ofHosts ? host : nil
                }
            }
        }
    }

    // MARK: Rules

    func classify(rule: Rule, for id: UUID) -> ChangeClass {
        Policy.classify(newRule: rule, against: state.config.target(id: id))
    }

    func propose(rule: Rule, nickname: String, for id: UUID) -> ProposalResult {
        var current = SharedStore.load()
        guard let index = current.config.targets.firstIndex(where: { $0.id == id }) else { return .unchanged }
        current.config.targets[index].nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = Self.assign(rule, to: id, in: &current)
        SharedStore.save(current)
        SharedStore.log("rule edit for \(id): \(result)")
        enforce(reason: "rule edit")
        // A rule landing on something already sent goes out too, so the other devices get
        // the hours as well as the name. The store is re-read: `enforce` folds names in.
        if result == .appliedNow, let target = SharedStore.load().config.target(id: id) {
            LinkFlow.resendIfSent(target, config: state.config, now: state.now)
        }
        return result
    }

    struct ApplyOutcome: Equatable {
        var appliedNow = 0
        var scheduled = 0
        var effectiveAt: Date?

        var message: String {
            var lines: [String] = []
            if appliedNow > 0 {
                lines.append("Applied to \(appliedNow) now.")
            }
            if scheduled > 0, let effectiveAt {
                let when = effectiveAt.formatted(date: .abbreviated, time: .shortened)
                lines.append(scheduled == 1
                    ? "1 loosens its rules, so it takes effect \(when)."
                    : "\(scheduled) loosen their rules, so they take effect \(when).")
            }
            if lines.isEmpty { return "Nothing changed. They already had these windows." }
            return lines.joined(separator: "\n\n")
        }
    }

    func apply(rule: Rule, nickname: String, for id: UUID, andTo others: [UUID]) -> ApplyOutcome {
        var current = SharedStore.load()
        if let index = current.config.targets.firstIndex(where: { $0.id == id }) {
            current.config.targets[index].nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var outcome = ApplyOutcome()
        for targetID in [id] + others {
            switch Self.assign(rule, to: targetID, in: &current) {
            case .appliedNow:
                outcome.appliedNow += 1
            case .scheduled(let date):
                outcome.scheduled += 1
                outcome.effectiveAt = date
            case .unchanged:
                break
            }
        }
        SharedStore.save(current)
        SharedStore.log("rule applied to \(1 + others.count) target(s): \(outcome.appliedNow) now, \(outcome.scheduled) scheduled")
        enforce(reason: "rule apply")
        for target in state.config.targets where ([id] + others).contains(target.id) {
            LinkFlow.resendIfSent(target, config: state.config, now: state.now)
        }
        return outcome
    }

    private static func assign(_ rule: Rule, to id: UUID, in state: inout SharedState) -> ProposalResult {
        guard let index = state.config.targets.firstIndex(where: { $0.id == id }) else { return .unchanged }
        let target = state.config.targets[index]
        guard !(target.rule?.isEquivalent(to: rule) ?? false) else { return .unchanged }
        state.pending.removeAll { change in
            if case .setRule(let targetID, _) = change.kind { return targetID == id }
            return false
        }
        if Policy.classify(newRule: rule, against: target) == .tightening {
            Forgiveness.record(previous: target.rule, on: &state.config.targets[index], at: state.now)
            state.config.targets[index].rule = rule
            return .appliedNow
        }
        let effectiveAt = state.now.addingTimeInterval(state.config.delay(for: target))
        Record.queue(PendingChange(kind: .setRule(targetID: id, rule: rule), effectiveAt: effectiveAt), in: &state, now: state.now)
        return .scheduled(effectiveAt)
    }

    func removeTarget(id: UUID) -> ProposalResult {
        var current = SharedStore.load()
        guard let target = current.config.target(id: id) else { return .unchanged }
        var result = ProposalResult.unchanged
        if target.rule == nil {
            current.config.targets.removeAll { $0.id == id }
            current.pending.removeAll { $0.targetID == id }
            result = .appliedNow
        } else if !current.pending.contains(where: { $0.kind == .removeTarget(targetID: id) }) {
            let effectiveAt = current.now.addingTimeInterval(current.config.delay(for: target))
            Record.queue(PendingChange(kind: .removeTarget(targetID: id), effectiveAt: effectiveAt), in: &current, now: current.now)
            result = .scheduled(effectiveAt)
        }
        SharedStore.save(current)
        enforce(reason: "remove target")
        return result
    }

    // MARK: Anchor

    enum AnchorOutcome: Equatable {
        case anchored, released, paired(PairedTag), wrongTag, cancelled, failed(String)
    }

    var anchorSelection: FamilyActivitySelection {
        var selection = FamilyActivitySelection(includeEntireCategory: true)
        for kind in state.config.anchor.kinds {
            switch kind {
            case .application(let token): selection.applicationTokens.insert(token)
            case .webDomain(let token): selection.webDomainTokens.insert(token)
            case .category(let token): selection.categoryTokens.insert(token)
            case .host: break
            }
        }
        return selection
    }

    private var ownApplicationToken: ApplicationToken? {
        guard let encoded = UsageReader.cachedKinds()?[Furlough.bundleID],
              let kind = try? JSONDecoder().decode(TargetKind.self, from: encoded),
              case .application(let token) = kind
        else { return nil }
        return token
    }

    func setAnchorSelection(_ selection: FamilyActivitySelection) {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored else { return }
        var kinds: [TargetKind] = []
        kinds += selection.applicationTokens.map(TargetKind.application)
        kinds += selection.webDomainTokens.map(TargetKind.webDomain)
        // Furlough itself can never become the anchor — anchoring it would take away the one
        // app that could unanchor it. Best-effort: only catches it where the token is already
        // identified (see `ownApplicationToken`); `Policy.decide` is the real backstop.
        if let own = ownApplicationToken {
            kinds.removeAll { $0 == .application(own) }
        }
        // .all(except:) only excepts app/site tokens, never categories — a category token here
        // would sit unread, so it's dropped for the everything-except scope.
        if !current.config.anchor.anchorsEverything {
            kinds += selection.categoryTokens.map(TargetKind.category)
        }
        kinds += current.config.anchor.kinds.filter(\.isHost)
        guard kinds != current.config.anchor.kinds else { return }
        current.config.anchor.kinds = kinds
        SharedStore.save(current)
        SharedStore.log("anchor: now \(current.config.anchor.anchorsEverything ? "lets through" : "holds") \(kinds.count) item(s)")
        enforce(reason: "anchor edit")
        settleLink(reason: "anchor edit")
        Task { await nameAnchoredKinds() }
    }

    func addToAnchor(targetIDs: [UUID]) {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored, !current.config.anchor.anchorsEverything else { return }
        let chosen = current.config.targets.filter { targetIDs.contains($0.id) }
        guard current.config.anchor.add(chosen) else { return }
        SharedStore.save(current)
        SharedStore.log("anchor: took in \(chosen.count) of the rules; now holds \(current.config.anchor.count) item(s)")
        enforce(reason: "anchor edit")
        settleLink(reason: "anchor edit")
    }

    func removeFromAnchor(targetIDs: [UUID]) {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored, !current.config.anchor.anchorsEverything else { return }
        let going = current.config.targets.filter { targetIDs.contains($0.id) }
        guard current.config.anchor.remove(going) else { return }
        SharedStore.save(current)
        SharedStore.log("anchor: let go of \(going.count); now holds \(current.config.anchor.count) item(s)")
        enforce(reason: "anchor edit")
    }

    @discardableResult
    func hold(_ kinds: [TargetKind]) -> Bool {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored, !current.config.anchor.anchorsEverything else { return false }
        let fresh = kinds.filter { !current.config.anchor.contains($0) }
        guard !fresh.isEmpty else { return true }
        current.config.anchor.kinds += fresh
        SharedStore.save(current)
        SharedStore.log("anchor: took in \(fresh.count) from the usage flow; now holds \(current.config.anchor.count) item(s)")
        enforce(reason: "anchor edit")
        settleLink(reason: "anchor edit")
        Task { await nameAnchoredKinds() }
        return true
    }

    func stopHolding(_ kinds: [TargetKind]) {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored, !current.config.anchor.anchorsEverything else { return }
        let going = Set(kinds)
        guard current.config.anchor.kinds.contains(where: going.contains) else { return }
        current.config.anchor.kinds.removeAll(where: going.contains)
        SharedStore.save(current)
        SharedStore.log("anchor: let go of \(going.count) the usage flow put on; now holds \(current.config.anchor.count) item(s)")
        enforce(reason: "anchor edit")
    }

    func targetForRule(_ kind: TargetKind) -> UUID {
        var current = SharedStore.load()
        if let existing = current.config.target(kind: kind) { return existing.id }
        let target = Target(kind: kind, rule: kind.isCategory ? .alwaysBlocked : nil)
        current.config.targets.append(target)
        SharedStore.save(current)
        SharedStore.log("added a target from the anchor's grid")
        enforce(reason: "add target")
        return target.id
    }

    func setAnchorScope(_ scope: AnchorProfile.Scope) {
        var current = SharedStore.load()
        guard !current.config.anchor.isAnchored, current.config.anchor.scope != scope else { return }
        current.config.anchor.scope = scope
        current.config.anchor.kinds = scope == .everythingExcept ? current.config.essentialKinds : []
        SharedStore.save(current)
        SharedStore.log("anchor: scope is now \(scope.rawValue); the list starts with \(current.config.anchor.count) item(s)")
        enforce(reason: "anchor scope")
    }

    /// The drop itself needs no tag (it's a tightening) but requires one paired, or there'd be no
    /// way back. `requiresTagToAnchor` puts a scan in front of the hand-press button anyway — see
    /// `anchorWithTag` — but the widget, Control Center, Siri and Shortcuts all call this directly
    /// and stay instant, since none of them can hold a tag up. `until` schedules a timed lift.
    /// Drop logic is shared with the widget extension via `AnchorDrop`; only the app can register
    /// the wake.
    func anchor(until: Date? = nil) -> AnchorOutcome {
        switch AnchorDrop.drop(until: until, reason: "anchor") {
        case .refused(.alreadyAnchored):
            reload()
            finishGuide(.anchor)
            return .anchored
        case .refused(let why):
            return .failed(why.message)
        case .anchored:
            enforce(reason: "anchor")
            finishGuide(.anchor)
            return .anchored
        }
    }

    func setAnchorSchedules(_ schedules: [AnchorSchedule]) -> ProposalResult {
        var current = SharedStore.load()
        let now = current.now
        Policy.liftExpiredAnchor(&current.config, now: now)
        guard !current.config.anchor.isAnchored else { return .unchanged }
        let before = current.pending.count
        current.pending.removeAll { if case .setAnchorSchedules = $0.kind { return true }; return false }
        let dropped = before - current.pending.count
        guard schedules != current.config.anchor.schedules else {
            guard dropped > 0 else { return .unchanged }
            Record.noteCancelled(dropped, in: &current, now: now)
            SharedStore.save(current)
            SharedStore.log("anchor schedule: cancelled the queued change")
            enforce(reason: "anchor schedule")
            return .unchanged
        }
        let result: ProposalResult
        switch Policy.classify(newSchedules: schedules, against: current.config.anchor.schedules) {
        case .tightening:
            current.config.anchor.schedules = schedules
            result = .appliedNow
        case .loosening:
            let effectiveAt = now.addingTimeInterval(TimeInterval(current.config.anchorDelayHours) * 3600)
            Record.queue(
                PendingChange(kind: .setAnchorSchedules(schedules), effectiveAt: effectiveAt),
                in: &current,
                now: now
            )
            result = .scheduled(effectiveAt)
        }
        SharedStore.save(current)
        SharedStore.log("anchor schedule: \(TimeFormat.anchorSchedules(schedules)) (\(result == .appliedNow ? "now" : "queued"))")
        enforce(reason: "anchor schedule")
        return result
    }

    enum TagRead: Equatable {
        case read(AnchorProfile.TagReading)
        case quiet
        case failed(String)
    }

    func readTag(prompt: String) async -> TagRead {
        let scanned: Data
        do {
            scanned = try await scanner.scan(prompt: prompt)
            lastTagScanAt = Date()
        } catch {
            if let scan = error as? TagScanner.ScanError, scan.isQuiet { return .quiet }
            return .failed(error.localizedDescription)
        }
        return .read(SharedStore.load().config.anchor.reading(of: scanned))
    }

    func stopReadingTags() { scanner.cancel() }

    func anchorWithTag(until: Date? = nil) async -> AnchorOutcome {
        let scanned: Data
        do {
            scanned = try await scanner.scan(prompt: "Hold your iPhone to your tag to anchor.")
            lastTagScanAt = Date()
        } catch {
            return outcome(for: error)
        }
        guard SharedStore.load().config.anchor.tag(matching: scanned) != nil else {
            SharedStore.log("refused to anchor: not a paired tag")
            return .wrongTag
        }
        return anchor(until: until)
    }

    func unanchorWithTag() async -> AnchorOutcome {
        let scanned: Data
        do {
            scanned = try await scanner.scan(prompt: "Hold your iPhone to the Furlough tag to weigh anchor.")
            lastTagScanAt = Date()
        } catch {
            return outcome(for: error)
        }
        return weighAnchor(with: scanned)
    }

    @discardableResult
    func weighAnchor(with scanned: Data) -> AnchorOutcome {
        var current = SharedStore.load()
        guard current.config.anchor.isAnchored else { return .released }
        guard let matched = current.config.anchor.tag(matching: scanned) else {
            SharedStore.log("refused to weigh anchor: not a paired tag")
            return .wrongTag
        }
        Record.noteAnchorReleased(&current, now: current.now)
        current.config.anchor.isAnchored = false
        current.config.anchor.anchoredAt = nil
        current.config.anchor.until = nil
        current.config.anchor.sequence += 1
        SharedStore.save(current)
        SharedStore.log("weighed anchor with \(matched.name)")
        enforce(reason: "weigh anchor")
        AnchorSync.publish(current.config.anchor, origin: .tagScan, now: current.now)
        return .released
    }

    // MARK: The anchor across devices

    @ObservationIgnored private var cloudObserver: (any NSObjectProtocol)?

    private(set) var cloudAvailable = AnchorCloud.isAvailable

    func refreshCloudAvailability(reason: String) {
        let available = AnchorCloud.isAvailable
        guard available != cloudAvailable else { return }
        cloudAvailable = available
        SharedStore.log("iCloud is \(available ? "reachable again" : "unreachable; the anchor cannot cross") (\(reason))")
    }

    /// iCloud only notifies a running app; the monitor's own pull-on-wake covers the
    /// closed-app case.
    private func observeCloud() {
        guard cloudObserver == nil else { return }
        cloudObserver = NotificationCenter.default.addObserver(
            forName: AnchorCloud.changeNotification, object: nil, queue: .main
        ) { notification in
            let accountChanged = AnchorCloud.isAccountChange(notification)
            Task { @MainActor in
                if accountChanged { AppModel.shared.refreshCloudAvailability(reason: "account changed") }
                AppModel.shared.applyRemoteAnchor(reason: accountChanged ? "iCloud account changed" : "iCloud changed")
            }
        }
    }

    private(set) var link = AnchorSync.linkStatus()

    func checkLink() {
        AnchorCloud.synchronize()
        refreshCloudAvailability(reason: "check link")
        applyRemoteAnchor(reason: "check link")
        refreshLink()
        SharedStore.log("link check: \(link.headline) — \(link.detail(now: clock.now))")
    }

    func applyRemoteAnchor(reason: String) {
        var current = SharedStore.load()
        let note = AnchorSync.pull(into: &current.config, now: current.now)
        let arrivals = LinkFlow.takeArrivals(&current, installed: { [:] })
        self.arrivals = arrivals.asks
        if !LinkFlow.anchorOwed.isEmpty { Task { await anchorArrivalsFromTheTables() } }
        guard note != nil || !arrivals.landed.isEmpty else { return }
        SharedStore.save(current)
        if let note { SharedStore.log("iCloud anchor (\(reason)): \(note)") }
        for landed in arrivals.landed { SharedStore.log("link: landed \(landed) (\(reason))") }
        refreshLink()
        if isAuthorized { enforce(reason: "iCloud") } else { reload() }
    }

    // MARK: The link

    private(set) var isEnrolled = DeviceLink.isEnrolled
    private(set) var devices: [LinkedDevice] = []
    private(set) var arrivals: [SharedAdditions.Landing] = []
    private(set) var outgoing: [SharedAddition] = []

    func refreshLink() {
        link = AnchorSync.linkStatus()
        isEnrolled = DeviceLink.isEnrolled
        devices = DeviceLink.others()
    }

    func setLinkPreferences(_ preferences: LinkPreferences) {
        guard preferences != state.config.link else { return }
        SharedStore.mutate { $0.config.link = preferences }
        SharedStore.log("link settings: site \(preferences.companionSite.rawValue), send \(preferences.sendAdditions.rawValue), accept \(preferences.acceptAdditions.rawValue)")
        reload()
        settleLink(reason: "link settings")
        applyRemoteAnchor(reason: "link settings")
    }

    func enrollDevice(name: String) {
        DeviceLink.enroll(name: name, now: state.now)
        SharedStore.log("link: joined as \(DeviceLink.name)")
        refreshLink()
        applyRemoteAnchor(reason: "joined the link")
        settleLink(reason: "joined the link")
    }

    func leaveLink() -> String? {
        if let refusal = DeviceLink.leave(anchorHoldsHere: state.config.anchor.isHolding(at: state.now), now: state.now) {
            return refusal.message
        }
        outgoing = []
        arrivals = []
        refreshLink()
        return nil
    }

    func revokeDevice(_ id: String) -> String? {
        if let refusal = DeviceLink.revoke(id, anchorHoldsHere: state.config.anchor.isHolding(at: state.now), now: state.now) {
            return refusal.message
        }
        refreshLink()
        return nil
    }

    func settleLink(reason: String) {
        autoLinkCompanions(reason: reason)
        outgoing = LinkFlow.settleAwaiting(config: state.config, now: state.now) {
            SharedStore.pruneAnchorNames(keeping: state.config.anchor.kinds)
            return SharedStore.anchorNames()
        }
        isEnrolled = DeviceLink.isEnrolled
    }

    func awaitsName(_ target: Target) -> Bool {
        guard state.config.link.companionSite == .always, case .application = target.kind else { return false }
        return learnedName(of: target) == nil && !companionDismissed.contains(target.id.uuidString)
    }

    private func autoLinkCompanions(reason: String) {
        guard state.config.link.companionSite == .always else { return }
        var current = SharedStore.load()
        var linked: [String] = []
        for target in state.config.targets where !companionDismissed.contains(target.id.uuidString) {
            guard case .sites(let hosts) = companion(for: target),
                  let index = current.config.targets.firstIndex(where: { $0.id == target.id })
            else { continue }
            for host in hosts where current.config.target(host: host) == nil {
                current.config.targets[index].also = (current.config.targets[index].also ?? []) + [.host(host)]
                linked.append(host)
            }
        }
        guard !linked.isEmpty else { return }
        SharedStore.save(current)
        SharedStore.log("linked the site beside the app, as told: \(linked.joined(separator: ", ")) (\(reason))")
        enforce(reason: "companion site")
    }

    func sendOutgoing(_ addition: SharedAddition) {
        LinkFlow.send(addition, now: state.now)
        outgoing.removeAll { $0.id == addition.id }
    }

    func declineOutgoing(_ addition: SharedAddition) {
        LinkFlow.decline(addition)
        outgoing.removeAll { $0.id == addition.id }
    }

    @discardableResult
    func acceptArrival(_ landing: SharedAdditions.Landing) -> String {
        var current = SharedStore.load()
        let touched = LinkFlow.accept(landing, in: &current)
        SharedStore.save(current)
        SharedStore.log("link: took \(landing.addition.title) from \(landing.addition.origin.prefix(8))")
        arrivals.removeAll { $0.addition.id == landing.addition.id }
        enforce(reason: "link arrival")
        let names = touched.compactMap { state.config.target(id: $0)?.displayName }
        var message = names.isEmpty ? "Nothing new to block." : "\(UtilityText.list(names)) \(names.count == 1 ? "is" : "are") in Furlough now."
        if landing.anchors { message += " \(names.count == 1 ? "It is" : "They are") on the Anchor's list here too." }
        if landing.rule != nil { message += " The rule came with it, and can be undone for \(Furlough.undoWindowMinutes) minutes." }
        if landing.appNeedsPicker {
            message += landing.addition.half == .anchor
                ? " Only Apple's picker can add the \(landing.addition.title) app itself: Change apps on this screen. Furlough adds it without asking where Screen Time data access lets it match the name."
                : " The \(landing.addition.title) app needs Apple's picker; its row offers it."
        }
        if landing.appNeedsPicker, landing.addition.half == .anchor {
            Task { await anchorArrivalsFromTheTables() }
        }
        return message
    }

    func declineArrival(_ landing: SharedAdditions.Landing) {
        SharedAdditions.decline(landing.addition)
        arrivals.removeAll { $0.addition.id == landing.addition.id }
    }

    /// Called by the Weigh Anchor intent. Deferred until foreground: the intent can run before
    /// or after the scene activates, and NFC only works in the foreground, so whichever happens
    /// second triggers the scan.
    func requestWeighAnchor() {
        wantsWeighAnchor = true
        weighAnchorIfInFront()
    }

    func weighAnchorIfInFront() {
        guard wantsWeighAnchor, UIApplication.shared.applicationState == .active else { return }
        wantsWeighAnchor = false
        guard state.config.anchor.isAnchored else {
            notice = "Nothing is anchored."
            return
        }
        Task {
            switch await unanchorWithTag() {
            case .released: notice = "Anchor weighed. Everything it held is back on its own rules."
            case .wrongTag: notice = "That is not a paired tag. The anchor holds."
            case .failed(let why): notice = why
            case .anchored, .paired, .cancelled: break
            }
        }
    }

    func pairTag() async -> AnchorOutcome {
        if let refusal = state.config.anchor.pairingRefusal { return .failed(refusal) }
        let scanned: Data
        do {
            scanned = try await scanner.scan(prompt: "Hold your iPhone to the tag you want to pair.")
        } catch {
            return outcome(for: error)
        }
        return pair(identifier: scanned)
    }

    @discardableResult
    func pair(identifier scanned: Data) -> AnchorOutcome {
        var current = SharedStore.load()
        if let refusal = current.config.anchor.pairingRefusal { return .failed(refusal) }
        if let already = current.config.anchor.tag(matching: scanned) {
            return .failed("That tag is already paired, as \(already.name).")
        }
        let isFirst = current.config.anchor.tags.isEmpty
        let tag = PairedTag(id: scanned, name: current.config.anchor.nextTagName)
        current.config.anchor.tags.append(tag)
        SharedStore.save(current)
        SharedStore.log("paired an anchor tag: \(tag.name)")
        reload()
        if isFirst, !hasSeenTagPlacement { noteTagPlacementShown(for: tag) }
        return .paired(tag)
    }

    /// Flag is set immediately (not on dismiss) since a swiped-away sheet still counts as
    /// shown. Delayed by a beat because SwiftUI drops a sheet presented while an alert is still
    /// dismissing — one pairing path is an alert.
    private func noteTagPlacementShown(for tag: PairedTag) {
        UserDefaults.standard.set(true, forKey: Self.tagPlacementKey)
        hasSeenTagPlacement = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            placingTagID = tag.id
        }
    }

    func renameTag(id: Data, to name: String) {
        let trimmed = String(
            name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(PairedTag.maxNameLength)
        )
        guard !trimmed.isEmpty else { return }
        SharedStore.mutate { state in
            guard !state.config.anchor.isAnchored,
                  let index = state.config.anchor.tags.firstIndex(where: { $0.id == id })
            else { return }
            state.config.anchor.tags[index].name = trimmed
        }
        reload()
    }

    func unpairTag(id: Data) {
        SharedStore.mutate { state in
            guard !state.config.anchor.isAnchored else { return }
            state.config.anchor.tags.removeAll { $0.id == id }
        }
        SharedStore.log("forgot an anchor tag")
        reload()
    }

    private func outcome(for error: any Error) -> AnchorOutcome {
        if let scan = error as? TagScanner.ScanError, scan.isQuiet { return .cancelled }
        return .failed(error.localizedDescription)
    }

    var anchorCaution: (text: String, isSevere: Bool)? {
        guard let warning = state.config.anchorWarning,
              let text = UtilityText.anchoring(
                names: warning.names,
                utility: warning.utility,
                detail: warning.detail
              )
        else { return nil }
        return (text, warning.utility == .essential)
    }

    func setUtility(_ level: Utility, for id: UUID) -> ProposalResult {
        var current = SharedStore.load()
        guard let target = current.config.target(id: id) else { return .unchanged }
        let queued = current.pending.contains { change in
            if case .setUtility(let targetID, _) = change.kind { return targetID == id }
            return false
        }
        let plan = Policy.plan(utility: level, for: target, queued: queued)
        guard plan != .unchanged else { return .unchanged }
        current.pending.removeAll { change in
            if case .setUtility(let targetID, _) = change.kind { return targetID == id }
            return false
        }
        var result = ProposalResult.unchanged
        if plan == .now {
            if let index = current.config.targets.firstIndex(where: { $0.id == id }) {
                current.config.targets[index].utilityLevel = level
            }
            result = .appliedNow
        } else {
            let effectiveAt = current.now.addingTimeInterval(current.config.delay(for: target))
            Record.queue(PendingChange(kind: .setUtility(targetID: id, level: level), effectiveAt: effectiveAt), in: &current, now: current.now)
            result = .scheduled(effectiveAt)
        }
        SharedStore.save(current)
        SharedStore.log("utility for \(id): \(level.label), \(result)")
        enforce(reason: "utility edit")
        return result
    }

    func cancelPending(id: UUID) {
        SharedStore.mutate { state in
            let before = state.pending.count
            state.pending.removeAll { $0.id == id }
            Record.noteCancelled(before - state.pending.count, in: &state, now: state.now)
        }
        SharedStore.log("cancelled pending change \(id)")
        enforce(reason: "cancel pending")
    }

    func setDelay(hours: Int) -> ProposalResult {
        var current = SharedStore.load()
        let clamped = max(Furlough.minimumLoosenDelayHours, hours)
        guard clamped != current.config.loosenDelayHours else { return .unchanged }
        current.pending.removeAll { if case .setDelay = $0.kind { return true }; return false }
        var result = ProposalResult.unchanged
        if clamped > current.config.loosenDelayHours {
            current.config.loosenDelayHours = clamped
            result = .appliedNow
        } else {
            let effectiveAt = current.now.addingTimeInterval(current.config.longestDelay)
            Record.queue(PendingChange(kind: .setDelay(hours: clamped), effectiveAt: effectiveAt), in: &current, now: current.now)
            result = .scheduled(effectiveAt)
        }
        SharedStore.save(current)
        enforce(reason: "delay edit")
        return result
    }

    #if DEBUG || TESTING_TOOLS
    // MARK: Testing

    func resetEverything() {
        SharedStore.reset()
        ShieldReconciler.clearEverything()
        // A stale drop left in iCloud would anchor the phone again on its next pull.
        AnchorCloud.clear()
        DeviceLink.forget()
        LinkFlow.forget()
        outgoing = []
        arrivals = []
        refreshLink()
        companionDismissed = []
        UserDefaults.standard.removeObject(forKey: AppModel.companionDismissedKey)
        UserDefaults.standard.set(false, forKey: Self.wasAuthorizedKey)
        UserDefaults.standard.removeObject(forKey: Self.usageStepKey)
        hasSeenUsageStep = false
        showsUsageStep = false
        UserDefaults.standard.removeObject(forKey: Self.startHalfKey)
        UserDefaults.standard.removeObject(forKey: Self.bothHalvesKey)
        startHalf = .rules
        wantsBothHalves = false
        UserDefaults.standard.removeObject(forKey: Self.anchorPageAddsKey)
        anchorPageAdds = .anchor
        UserDefaults.standard.removeObject(forKey: Self.autoArmsReaderKey)
        autoArmsReader = false
        UserDefaults.standard.removeObject(forKey: Self.requiresTagToAnchorKey)
        requiresTagToAnchor = true
        UserDefaults.standard.removeObject(forKey: Self.anchorHapticsKey)
        anchorHaptics = true
        UserDefaults.standard.removeObject(forKey: Self.tagPlacementKey)
        hasSeenTagPlacement = false
        placingTagID = nil
        NotificationPreferences.forgetAll()
        mutedNotifications = []
        UserDefaults.standard.removeObject(forKey: Self.finishedGuidesKey)
        finishedGuides = []
        UserDefaults.standard.set(true, forKey: Self.restartsOnboardingKey)
        restartsOnboarding = true
        lastError = nil
        SharedStore.log("reset everything (Debug build)")
        // Before the revoke: this is the last moment the shields can be lifted through an
        // access iOS is still honouring.
        enforce(reason: "reset")
        Task { await revokeAuthorization() }
    }

    private func revokeAuthorization() async {
        await withCheckedContinuation { continuation in
            AuthorizationCenter.shared.revokeAuthorization { result in
                if case .failure(let error) = result {
                    SharedStore.log("revoking Screen Time access failed: \(error.localizedDescription)")
                }
                continuation.resume()
            }
        }
        note(AuthorizationCenter.shared.authorizationStatus)
        SharedStore.log("reset: Screen Time access is \(isAuthorized ? "still granted" : "handed back")")
    }

    private func finishOnboardingRestart() {
        guard restartsOnboarding else { return }
        UserDefaults.standard.set(false, forKey: Self.restartsOnboardingKey)
        restartsOnboarding = false
    }
    #endif
}
