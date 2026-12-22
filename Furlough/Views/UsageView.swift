import DeviceActivity
import FamilyControls
import SwiftUI

// Two paths chosen at runtime by `UsageReader.hasDataAccess`. With data access (iOS 26.4+) the
// app reads the fortnight itself and draws every card natively, with no `DeviceActivityReport`
// hosted at all. Without it, only the report extension ever sees a number, so cards are remote
// views stepped through one at a time, and Apply hands off to the picker + editor instead —
// nothing (not the app, not the rule, not even a tap) can come back out of that sandbox.
struct UsageView: View {
    enum Role { case onboarding, settings }
    var role: Role = .settings

    @Environment(AppModel.self) private var model
    @State private var summary: UsageSummary?
    @State private var advice: [Recommendation] = []
    @State private var failure: String?
    @State private var states: [String: UsageCardState] = [:]
    @State private var expanded: Set<String> = []
    @State private var optimistic: [String: Optimistic] = [:]
    @State private var trouble: [Trouble] = []
    @State private var finishing = false
    @State private var slow = false
    @State private var stopped = false
    @State private var landings: [String: Task<Void, Never>] = [:]
    @State private var phase = Phase.reading
    @State private var naming = false
    @State private var fromCache = false
    private static let namingAttempts = 3
    private static let finishReveal: Duration = .seconds(2)
    private static let finishPatience: Duration = .seconds(60)

    // checks it. `done` nil: no token yet, `land` is waiting for one. The name is kept either
    private struct Optimistic {
        var name: String
        var done: UsageCardState.Applied?
    }

    private struct Trouble: Identifiable {
        let key: String
        let name: String
        var id: String { key }
    }

    private enum Phase: Equatable {
        case reading
        case ready
        case failed(String)
        case nameless
    }
    @State private var destination = UsageDestination.both
    @State private var position = 1
    @State private var showPicker = false
    @State private var editing: EditingTarget?

    private struct EditingTarget: Identifiable, Hashable { let id: UUID }

    private var hasDataAccess: Bool { UsageReader.hasDataAccess(model.authorization) }

    private var offer: UsageOffer {
        let anchor = model.state.config.anchor
        guard !anchor.isAnchored, !anchor.anchorsEverything else { return .rules }
        if model.wantsBothHalves { return .both }
        return model.startHalf == .anchor ? .anchor : .rules
    }

    private var couldHaveDataAccess: Bool {
        guard #available(iOS 26.4, *) else { return false }
        return model.isAuthorized && !hasDataAccess
    }

    var body: some View {
        switch role {
        case .onboarding: NavigationStack { page }
        case .settings: page
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                intro
                if hasDataAccess {
                    suggestions
                } else {
                    tour
                    if couldHaveDataAccess { dataAccessCard }
                }
                closing
            }
            .padding(.horizontal, 16)
            .padding(.top, role == .onboarding ? 8 : 0)
            .padding(.bottom, trouble.isEmpty ? 40 : 190)
            .animation(.easeInOut(duration: 0.2), value: trouble.isEmpty)
        }
        .background(EmberWall())
        .overlay(alignment: .bottom) {
            if !trouble.isEmpty {
                UsageTroubleToast(
                    names: trouble.map(\.name),
                    retry: retryTrouble,
                    dismiss: { withAnimation(.easeInOut(duration: 0.2)) { trouble = [] } }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(role == .onboarding ? "" : "Usage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editing) { RuleEditorView(targetID: $0.id) }
        .task(id: model.authorization) { await load() }
        // Seeded with the existing selection: both destinations replace the whole list rather
        // than add to it. Cancel hands nothing back, so a cancelled trip changes nothing.
        .activityPicker(
            isPresented: $showPicker,
            header: "Choose the app this card is about",
            footer: offer == .anchor
                ? "Pick the one the card names. It goes on the Anchor's list."
                : "Pick the one the card names. The next screen is where its rule is written.",
            initial: offer == .anchor ? model.anchorSelection : model.pickerSelection,
            done: addPicked
        )
    }

    // MARK: The page's own words

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Last \(UsageReader.days) days", color: Ember.amber)
            Text(role == .onboarding ? "Where your time went" : "Where the time goes")
                .emberDisplay(30)
                .foregroundStyle(Ember.cream)
            Text(hasDataAccess ? lead : sandboxLead)
                .emberBody(14)
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lead: String {
        switch offer {
        case .rules:
            "One card an app, heaviest first. Each suggestion closes the hours the time actually falls in and keeps half of what you spend."
        case .anchor:
            "One card an app, heaviest first. Take in the ones you want out of reach, and the Anchor holds them the moment you drop it."
        case .both:
            "One card an app, heaviest first. Each suggestion closes the hours the time actually falls in and keeps half of what you spend — and you say whether it lands on Rules, the Anchor, or both."
        }
    }

    private var sandboxLead: String {
        offer == .anchor
            ? "Screen Time draws these cards inside a sandbox of its own. Furlough cannot read a number off one or press a button for you, so read the card, then choose the app to put on the Anchor's list."
            : "Screen Time draws these cards inside a sandbox of its own. Furlough cannot read a number off one or press a button for you, so read the card, then add the app and write the rule it shows."
    }

    // MARK: Path A — the app has the numbers

    @ViewBuilder
    private var suggestions: some View {
        switch phase {
        case .reading:
            waiting("Reading the last \(UsageReader.days) days…")
        case .failed(let reason):
            problem(
                eyebrow: "Screen Time said no",
                body: reason,
                hint: "Nothing was read, so nothing has changed."
            )
        case .nameless:
            problem(
                eyebrow: "Could not read your Screen Time",
                body: "Furlough got the hours but Screen Time would not say what the apps are called, and a card that cannot name the app is not one anybody can judge.",
                hint: offer == .anchor
                    ? "Choose the apps you want held by hand instead."
                    : "Choose the apps you want to manage by hand instead."
            )
        case .ready:
            if advice.isEmpty {
                Text("Nothing on this phone passes \(Int(UsageAnalysis.minimumDailyMinutes)) minutes a day. There is nothing here worth \(offer == .anchor ? "holding" : "a rule").")
                    .emberBody(13)
                    .foregroundStyle(Ember.muted)
                    .padding(16)
                    .emberCard()
            } else if let summary {
                ForEach(shown) { item in
                    if let entry = summary.entry(for: item) {
                        card(item, entry, days: summary.totalDays)
                    }
                }
                if naming, shown.count < advice.count {
                    heldBack(advice.count - shown.count)
                }
            }
        }
    }

    private var shown: [Recommendation] {
        guard let summary else { return [] }
        return advice.filter { summary.entry(for: $0)?.isNamed == true }
    }

    private func heldBack(_ count: Int) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(Ember.amber).controlSize(.small)
            Text(count == 1
                ? "Asking Screen Time about one more app…"
                : "Asking Screen Time about \(count) more apps…")
                .emberBody(12)
                .foregroundStyle(Ember.faint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func waiting(_ line: String) -> some View {
        VStack(spacing: 16) {
            LivingHourglass(state: .open(level: 0.55, warned: false))
                .compositingGroup()
                .frame(width: 52, height: 70)
                .shadow(color: Ember.amber.opacity(0.4), radius: 18)
            Text(line)
                .emberBody(13)
                .foregroundStyle(Ember.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .padding(.horizontal, 16)
        .emberCard()
    }

    private func problem(eyebrow: String, body: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: eyebrow, color: Ember.ember)
            Text(body)
                .emberBody(13)
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(hint)
                .emberBody(13)
                .foregroundStyle(Ember.cream)
                .fixedSize(horizontal: false, vertical: true)
            ProminentButton(title: "Choose apps by hand", action: openPicker)
            GhostButton(title: "Try again", color: Ember.amber) { Task { await restart() } }
        }
        .padding(16)
        .emberCard()
    }

    @ViewBuilder
    private func card(_ item: Recommendation, _ entry: UsageEntry, days: Int) -> some View {
        let state = states[item.key] ?? .offered
        switch state {
        case .skipped:
            UsageSkippedLine(item: item, entry: entry, offer: offer) {
                withAnimation(.easeInOut(duration: 0.2)) { states[item.key] = .offered }
            }
        case .applied(let done) where !expanded.contains(item.key):
            UsageAppliedLine(
                item: item,
                entry: entry,
                done: done,
                undo: { undo(item) },
                expand: { withAnimation(.easeInOut(duration: 0.2)) { _ = expanded.insert(item.key) } }
            )
        default:
            UsageSuggestionCard(
                item: item,
                entry: entry,
                days: days,
                state: state,
                offer: offer,
                destination: $destination,
                apply: { apply(item, entry) },
                skip: { withAnimation(.easeInOut(duration: 0.2)) { states[item.key] = .skipped } },
                undo: { undo(item) },
                collapse: { withAnimation(.easeInOut(duration: 0.2)) { _ = expanded.remove(item.key) } }
            )
        }
    }

    // Where iOS won't show the new prompt directly, toggling Furlough off/on under Screen Time
    // makes the next `requestAuthorization` call fresh.
    private var dataAccessCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Apply with one tap")
            Text("With data access, Furlough reads these numbers itself: the cards come back inside the app and every suggestion gets an Apply button. Nothing leaves the phone.")
                .emberBody(13)
                .foregroundStyle(Ember.muted)
                .fixedSize(horizontal: false, vertical: true)
            GhostButton(title: "Allow data access") { Task { await model.requestAuthorization() } }
            Text("If no prompt appears, turn Furlough off and back on under Settings › Screen Time › Apps with Screen Time Access, then come back here.")
                .emberBody(11)
                .foregroundStyle(Ember.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .emberCard()
    }

    // MARK: Path B — Screen Time has the numbers, and keeps them

    // Fixed frame, one card at a time: a DeviceActivityReport can't report its own height, and
    // rendering several at once made the old page stutter.
    private var tour: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceActivityReport(.rank(position), filter: UsageReader.filter())
                .frame(height: UsageReportFrame.height)
                .id(position)
            HStack {
                step("Previous", systemImage: "chevron.left", enabled: position > 1) { position -= 1 }
                Spacer()
                Eyebrow(text: "\(position) of \(UsageAnalysis.rankLimit)")
                Spacer()
                step("Next", systemImage: "chevron.right", trailing: true, enabled: position < UsageAnalysis.rankLimit) {
                    position += 1
                }
            }
            ProminentButton(title: offer == .anchor ? "Hold this app" : "Manage this app", action: openPicker)
            Footnote(text: offer == .anchor
                ? "Apple's picker opens on its own list of apps. Pick the one the card names, and it goes on the Anchor's list — out of reach the moment you drop it."
                : "Apple's picker opens on its own list of apps. Pick the one the card names, and the rule editor opens next so you can write what the card showed.")
        }
    }

    private func openPicker() {
        showPicker = true
    }

    private func step(
        _ title: String,
        systemImage: String,
        trailing: Bool = false,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !trailing { Image(systemName: systemImage).font(.system(size: 11, weight: .semibold)) }
                Text(title).emberBody(13, .semibold)
                if trailing { Image(systemName: systemImage).font(.system(size: 11, weight: .semibold)) }
            }
            .foregroundStyle(enabled ? Ember.amber : Ember.faint)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func addPicked(_ picked: FamilyActivitySelection) {
        guard offer != .anchor else {
            model.setAnchorSelection(picked)
            return
        }
        let before = Set(model.state.config.targets.map(\.id))
        let result = model.applyPicker(picked)
        guard result.added > 0 else { return }
        model.reload()
        editing = model.state.config.targets.first { !before.contains($0.id) }.map { EditingTarget(id: $0.id) }
    }

    // MARK: Closing

    @ViewBuilder
    private var closing: some View {
        if !applied.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(text: "So far", color: Ember.moss)
                Text(closingLine)
                    .emberBody(14)
                    .foregroundStyle(Ember.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .emberCard()
        }
        if role == .onboarding {
            UsageFinishButton(title: finishTitle, finishing: finishing) { Task { await finish() } }
                .padding(.top, 4)
            if slow {
                UsageFinishEscape(cancel: cancelFinish, background: finishInBackground)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Footnote(
                text: slow
                    ? "Screen Time is taking its time. Finish in the background and the rest land when it answers; cancel and they go back on offer, with nothing written."
                    : "You can run this again any time from Settings › Where the time goes.",
                alignment: .center
            )
        }
    }

    private var finishTitle: String { applied.isEmpty ? "Skip for now" : "Done" }

    private var applied: [Recommendation] {
        advice.filter {
            if case .applied = states[$0.key] { return true }
            return false
        }
    }

    private func done(_ item: Recommendation) -> UsageCardState.Applied? {
        guard case .applied(let done) = states[item.key] else { return nil }
        return done
    }

    private var closingLine: String {
        var lines: [String] = []
        let ruled = applied.filter { done($0)?.rules == true }
        if !ruled.isEmpty {
            let apps = ruled.count == 1 ? "1 app" : "\(ruled.count) apps"
            let saved = ruled.reduce(0) { total, item in
                total + max(0, Int(item.averageDailyMinutes.rounded()) - item.rule.dailyBudgetMinutes)
            } / 5 * 5
            lines.append(saved >= 5
                ? "\(apps) managed, about \(TimeFormat.budget(saved)) a day taken back."
                : "\(apps) managed.")
        }
        let held = applied.filter { done($0)?.holds == true }
        if !held.isEmpty {
            lines.append(held.count == 1
                ? "1 app on the Anchor's list, out of reach when you drop it."
                : "\(held.count) apps on the Anchor's list, out of reach when you drop it.")
        }
        return lines.joined(separator: " ")
    }

    // MARK: Doing it

    private func load() async {
        guard #available(iOS 26.4, *), hasDataAccess, summary == nil else { return }
        phase = .reading
        UsageReader.warmTokens()
        do {
            let read = try await UsageReader.summary().folded(in: model.state.config)
            advice = read.recommendations
            summary = read
            SharedStore.log("usage: \(read.entries.count) entries, \(advice.count) worth a rule, \(unnamed) not in the tables")
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        fillFromCache()
        phase = .ready
        await nameApps()
    }

    private func fillFromCache() {
        guard let read = summary, let cache = SharedStore.tokenCache(), !cache.entries.isEmpty else { return }
        guard let filled = try? UsageReader.fillingTokens(in: read, from: cache.entries) else { return }
        let folded = filled.folded(in: model.state.config)
        summary = folded
        advice = folded.recommendations
        fromCache = true
        let have = advice.filter { folded.entry(for: $0)?.targetKind != nil }.count
        SharedStore.log("usage: \(have) of \(advice.count) tokens from the cache, written \(cache.age()) ago")
    }

    private func restart() async {
        summary = nil
        advice = []
        fromCache = false
        for task in landings.values { task.cancel() }
        landings = [:]
        optimistic = [:]
        trouble = []
        await load()
    }

    // `UsageReader.fillingTokens` (Screen Time's own store) is the only way to a token, and it's
    // unreliable — it can answer, come back empty, throw, or hang — so it's retried a few times.
    // A fresh answer resolves every entry, so a cache token for an app since deleted is dropped
    // along with its card, which would otherwise have no name and no token to write a rule on.
    private func nameApps() async {
        guard #available(iOS 26.4, *) else { return }
        naming = true
        defer { naming = false }
        for attempt in 1...Self.namingAttempts {
            guard let read = summary else { return }
            do {
                let pass = try await UsageReader.fillingTokens(in: read, within: UsageReader.patience)
                summary = pass.summary
                SharedStore.log("usage: naming attempt \(attempt) \(pass.answered ? "answered" : "came back empty"), \(tokenless) of \(advice.count) still without a token")
                if pass.answered {
                    fromCache = false
                    break
                }
            } catch is UsageReader.Unanswered {
                SharedStore.log("usage: naming attempt \(attempt) unanswered after \(UsageReader.patience.components.seconds) s")
            } catch {
                SharedStore.log("usage: naming attempt \(attempt) failed: \(error.localizedDescription)")
            }
            guard !Task.isCancelled, attempt < Self.namingAttempts else { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard !Task.isCancelled else { return }
        if let read = summary {
            let folded = read.folded(in: model.state.config)
            if folded.entries.count != read.entries.count {
                SharedStore.log("usage: folded \(read.entries.count - folded.entries.count) linked half/halves into their rows")
            }
            summary = folded
            advice = folded.recommendations
        }
        let named = shown
        phase = (!advice.isEmpty && named.isEmpty) ? .nameless : .ready
        advice = named
        confirm()
    }

    private var unnamed: Int { advice.count - shown.count }

    private var tokenless: Int {
        guard let summary else { return 0 }
        return advice.filter { summary.entry(for: $0)?.targetKind == nil }.count
    }

    private func apply(_ item: Recommendation, _ entry: UsageEntry) {
        guard #available(iOS 26.4, *) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { trouble.removeAll { $0.key == item.key } }

        guard let kind = entry.targetKind else {
            var done = UsageCardState.Applied(message: "")
            done.owed = landing()
            settle(item, done)
            optimistic[item.key] = Optimistic(name: entry.plainName, done: nil)
            landings[item.key]?.cancel()
            landings[item.key] = Task { await land(item, entry) }
            return
        }
        switch write(item, entry, on: kind) {
        case .success(let done):
            settle(item, done)
            if fromCache { optimistic[item.key] = Optimistic(name: entry.plainName, done: done) }
        case .failure(let refusal):
            states[item.key] = .failed(refusal.reason)
        }
    }

    private func write(
        _ item: Recommendation,
        _ entry: UsageEntry,
        on kind: TargetKind
    ) -> Result<UsageCardState.Applied, AppModel.UsageRefusal> {
        let landing = landing()
        return model.applyUsage(
            rule: item.rule, to: kind, named: entry.plainName,
            writesRule: landing.writesRule, holds: landing.holds
        )
        .map { UsageCardState.Applied($0) }
    }

    private func settle(_ item: Recommendation, _ done: UsageCardState.Applied) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expanded.remove(item.key)
            states[item.key] = .applied(done)
        }
    }

    private func land(_ item: Recommendation, _ entry: UsageEntry) async {
        guard #available(iOS 26.4, *) else { return }
        while naming, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard !Task.isCancelled else { return }
        guard isPending(item) else {
            optimistic[item.key] = nil
            return
        }
        var found = summary?.entry(for: item)?.targetKind
        if found == nil {
            found = try? await UsageReader.kind(forKey: entry.key, within: UsageReader.patience)
        }
        guard !Task.isCancelled else { return }
        optimistic[item.key] = nil
        guard isPending(item) else { return }
        guard let kind = found else {
            SharedStore.log("usage: \(entry.key) was applied optimistically and Screen Time never named it")
            giveUp(item, name: entry.plainName, done: nil)
            return
        }
        switch write(item, summary?.entry(for: item) ?? entry, on: kind) {
        case .success(let done): settle(item, done)
        case .failure(let refusal): states[item.key] = .failed(refusal.reason)
        }
    }

    // `fillingTokens` clears each entry's token before re-resolving it, so a card that lost its
    // token belongs to an app no longer installed — take that work back off.
    private func confirm() {
        guard let read = summary else { return }
        let alive = Set(read.entries.compactMap { $0.targetKind != nil ? $0.key : nil })
        for (key, pending) in optimistic {
            guard let done = pending.done else { continue }
            optimistic[key] = nil
            guard !alive.contains(key) else { continue }
            guard isApplied(key) else { continue }
            guard let item = advice.first(where: { $0.key == key }) else {
                takeBack(done)
                trouble.append(Trouble(key: key, name: pending.name))
                continue
            }
            SharedStore.log("usage: took \(key) back — the cache's token named an app Screen Time no longer has")
            giveUp(item, name: pending.name, done: done)
        }
    }

    private func isPending(_ item: Recommendation) -> Bool {
        guard case .applied(let done) = states[item.key] else { return false }
        return done.pending
    }

    private func isApplied(_ key: String) -> Bool {
        guard case .applied(let done) = states[key] else { return false }
        return !done.pending
    }

    private func takeBack(_ done: UsageCardState.Applied) {
        if !done.heldKinds.isEmpty { model.stopHolding(done.heldKinds) }
        if let targetID = done.targetID, done.fresh { _ = model.undoFreshTarget(targetID) }
    }

    private func giveUp(_ item: Recommendation, name: String, done: UsageCardState.Applied?) {
        if let done { takeBack(done) }
        withAnimation(.easeInOut(duration: 0.2)) {
            states[item.key] = .offered
            trouble.removeAll { $0.key == item.key }
            trouble.append(Trouble(key: item.key, name: name))
        }
    }

    private func retryTrouble() {
        let again = trouble
        withAnimation(.easeInOut(duration: 0.2)) { trouble = [] }
        for one in again {
            guard let item = advice.first(where: { $0.key == one.key }),
                  let entry = summary?.entry(for: item)
            else { continue }
            apply(item, entry)
        }
    }

    private func finish() async {
        guard !finishing else { return }
        let known = Set(trouble.map(\.key))
        if !optimistic.isEmpty {
            finishing = true
            stopped = false
            let started = ContinuousClock.now
            while !optimistic.isEmpty, !stopped, ContinuousClock.now < started.advanced(by: Self.finishPatience) {
                if !slow, ContinuousClock.now >= started.advanced(by: Self.finishReveal) {
                    withAnimation(.easeInOut(duration: 0.25)) { slow = true }
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            let stuck = !optimistic.isEmpty && !stopped
            finishing = false
            withAnimation(.easeInOut(duration: 0.2)) { slow = false }
            if stopped { return }
            if stuck {
                finishInBackground()
                return
            }
        }
        guard trouble.allSatisfy({ known.contains($0.key) }) else { return }
        model.finishUsageStep()
    }

    private func cancelFinish() {
        for (key, pending) in optimistic where pending.done == nil {
            landings[key]?.cancel()
            landings[key] = nil
            optimistic[key] = nil
            withAnimation(.easeInOut(duration: 0.2)) { states[key] = .offered }
        }
        stopped = true
    }

    private func finishInBackground() {
        var owed: [AppModel.UsageOwed] = []
        for (key, pending) in optimistic where pending.done == nil {
            landings[key]?.cancel()
            landings[key] = nil
            guard let item = advice.first(where: { $0.key == key }),
                  case .applied(let done) = states[key], let landing = done.owed
            else { continue }
            owed.append(AppModel.UsageOwed(
                key: key, name: pending.name, rule: item.rule,
                writesRule: landing.writesRule, holds: landing.holds
            ))
        }
        optimistic = [:]
        stopped = true
        model.finishUsageInBackground(owed)
        model.finishUsageStep()
    }

    private func landing() -> UsageDestination {
        switch offer {
        case .rules: .rules
        case .anchor: .anchor
        case .both: destination
        }
    }

    private func undo(_ item: Recommendation) {
        guard case .applied(let done) = states[item.key], done.canUndo else { return }
        if done.pending {
            landings[item.key]?.cancel()
            landings[item.key] = nil
            optimistic[item.key] = nil
        }
        if !done.heldKinds.isEmpty { model.stopHolding(done.heldKinds) }
        if let targetID = done.targetID, !model.undoFreshTarget(targetID) {
            states[item.key] = .failed("Furlough has held this rule too long to take it straight back. Loosen it from the rule editor instead.")
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            expanded.remove(item.key)
            states[item.key] = .offered
        }
    }
}
