import AudioToolbox
import SwiftUI
import UIKit

struct AnchorPage: View {
    let isCurrent: Bool
    let onChooseApps: () -> Void
    let onOpenRule: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @State private var message: String?
    @State private var draftName = ""
    @State private var liftsBySelf = false
    @State private var liftMinute = 18 * 60
    @State private var pickingLift = false
    @State private var listening = false
    @State private var droppingWithTag: PairedTag?
    @State private var pairingScanned: Data?
    @State private var pairingError: String?
    @State private var showConfirmMark = false
    @State private var showingHeldApps = false

    @Environment(\.scenePhase) private var scenePhase

    private var anchor: AnchorProfile { model.state.config.anchor }
    private var anchorCaution: (text: String, isSevere: Bool)? { model.anchorCaution }

    private var guide: HalfGuide {
        HalfGuide.anchor(config: model.state.config, finished: model.finishedGuides.contains(.anchor))
    }

    var body: some View {
        withPresentations(
            ScrollView {
                Group {
                    if guide.isRunning { guidePane } else { setUpPane }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 48)
                .emberPageWidth()
            }
            .task(id: isCurrent) {
                guard isCurrent, model.autoArmsReader, anchor.isAnchored || anchor.canAnchor else { return }
                await listen()
            }
            .onChange(of: isCurrent) { _, current in
                if !current { model.stopReadingTags() }
            }
            .onDisappear { model.stopReadingTags() }
            // Backgrounding only: Apple's own scan sheet also takes the scene to `.inactive`,
            // which would cancel the reader the moment it's armed if handled there too.
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.stopReadingTags() }
            }
            // Apple Pay's blip, either way: locking and lifting are each an ending, not a step
            // midway. Gated on `isCurrent` so the pre-built adjacent page doesn't double it.
            // All three thirds of the confirmation — haptic, sound, mark — fire from this one
            // block now. The haptic used to be a separate `.sensoryFeedback(.success)`, SwiftUI's
            // gentle notification-style tap; Zach couldn't actually feel it on his phone, so it's
            // `UIImpactFeedbackGenerator(style: .heavy)` instead — a real physical thud, not a
            // light double-tap. **Not conditioned on a tag scan**: the assumption that
            // `TagScanner`'s `session.alertMessage = "Tag read."` + `session.invalidate()`
            // already shows the system sheet's own native checkmark turned out wrong on a real
            // device (2026-09-25, ringer at max, nothing seen or heard) — secondhand sources said
            // otherwise, but Apple's own docs page is a JS-rendered SPA this session couldn't
            // actually read, so it was never verified firsthand. `AppModel.lastTagScanAt` still
            // exists and is still stamped (harmless, and worth keeping in case `TagScanner`
            // changes later), just not read here. The sound is
            // `Furlough/Sounds/anchor-confirm.wav`, a synthesized three-note ascending chime —
            // bundled because `AudioServicesPlaySystemSound`'s undocumented system IDs have
            // nothing close to it. `showConfirmMark` drives `AnchorConfirmMark` over the glyph in
            // `stateCard`; it clears itself once the mark has drawn in, held, and faded.
            .onChange(of: anchor.isAnchored) { _, _ in
                guard isCurrent, model.anchorHaptics else { return }
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                AudioServicesPlaySystemSound(AnchorConfirmSound.id)
                showConfirmMark = true
                Task {
                    try? await Task.sleep(for: .milliseconds(900))
                    showConfirmMark = false
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 40)
                    .onEnded { value in
                        guard isCurrent, !listening, TagScanner.isAvailable else { return }
                        let horizontal = value.translation.width
                        let vertical = value.translation.height
                        guard horizontal < -60, abs(horizontal) > abs(vertical) * 1.5 else { return }
                        Task { await listen() }
                    }
            )
        )
    }

    private var guidePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.cloudAvailable {
                CautionBanner(text: AnchorSync.cutOffWarning, isSevere: true)
                    .padding(.bottom, 6)
            }
            GuideCard(guide: guide) { guideButton(at: guide.live) }
        }
    }

    @ViewBuilder
    private func guideButton(at live: Int?) -> some View {
        switch live {
        case 0:
            if TagScanner.isAvailable {
                GuideButton(
                    title: listening ? "Listening…" : "Hold a tag up",
                    systemImage: "wave.3.right"
                ) {
                    Task { await listen() }
                }
                .disabled(listening)
            } else {
                Text("This iPhone has no reader Furlough can use, so a tag cannot be paired on it.")
                    .emberBody(11.5)
                    .foregroundStyle(Ember.ember)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case 1:
            GuideButton(title: "Choose apps", systemImage: "plus") { chooseApps() }
        case 2:
            AnchorToggleButton()
        default:
            EmptyView()
        }
    }

    private var setUpPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            LinkTraffic(half: .anchor)
                .padding(.bottom, 6)
            if anchor.isAnchored {
                anchoredPane
            } else {
                stateCard
                SectionLabel(text: anchor.anchorsEverything ? "Stays open" : "Held")
                appsCard
                SectionLabel(text: "Settings")
                settingsCard
                Footnote(text: listFootnote)
                    .padding(.top, 8)
            }
        }
    }

    private var anchoredPane: some View {
        VStack(spacing: 22) {
            AnchorToggleButton(heroStyle: true)
            VStack(spacing: 4) {
                Eyebrow(text: "Anchored", color: Ember.ember)
                Text(stateLine)
                    .emberBody(13)
                    .foregroundStyle(Ember.cream)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hasAnchoredPanePills {
                HStack(spacing: 10) {
                    if !anchor.kinds.isEmpty {
                        Button { showingHeldApps = true } label: {
                            anchoredPill(anchor.anchorsEverything ? "View exceptions" : "View held apps")
                        }
                        .buttonStyle(.plain)
                    }
                    if model.link.isLinked, !model.devices.isEmpty {
                        NavigationLink { AnchorMacScreen() } label: {
                            anchoredPill("Devices")
                        }
                    }
                    if let until = anchor.until {
                        anchoredPill("Lifts \(TimeFormat.clock(until))")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
        .padding(.horizontal, 16)
        .sheet(isPresented: $showingHeldApps) {
            NavigationStack {
                ScrollView {
                    appsCard
                        .padding(16)
                }
                .background(Ember.ground)
                .navigationTitle(anchor.anchorsEverything ? "Stays open" : "Held")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var hasAnchoredPanePills: Bool {
        (!anchor.kinds.isEmpty) || (model.link.isLinked && !model.devices.isEmpty) || anchor.until != nil
    }

    private func anchoredPill(_ text: String) -> some View {
        Text(text)
            .emberBody(12, .semibold)
            .foregroundStyle(Ember.cream)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func withPresentations(_ content: some View) -> some View {
        content
            .sheet(isPresented: $pickingLift) {
                TimePickerSheet(title: "Lifts at", minute: $liftMinute)
            }
            .alert("Anchor", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog(
                "Anchor with \(droppingWithTag?.name ?? "this tag")?",
                isPresented: Binding(get: { droppingWithTag != nil }, set: { if !$0 { droppingWithTag = nil } }),
                titleVisibility: .visible
            ) {
                Button("Anchor now", role: anchorCaution?.isSevere == true ? .destructive : nil) {
                    droppingWithTag = nil
                    dropWithTag()
                }
                Button("Not yet", role: .cancel) { droppingWithTag = nil }
            } message: {
                Text(tagDropMessage)
            }
            // A refused pairing is said inside this sheet, which stays up: SwiftUI drops the
            // second of two presentations requested in the same breath, so it can't hand off
            // to the "Anchor" alert above. The error clears only once the sheet has gone, so
            // it doesn't vanish mid-slide on a cancel.
            .sheet(
                isPresented: Binding(get: { pairingScanned != nil }, set: { if !$0 { pairingScanned = nil } }),
                onDismiss: { pairingError = nil }
            ) {
                NamingSheet(
                    title: anchor.isPaired ? "Pair this as another key?" : "Pair this tag?",
                    message: anchor.isPaired
                        ? "Furlough does not know this tag. Every paired tag lifts the anchor on its own, so this is a key at a second place — \(tagCount) used. Name it for the place it will live in."
                        : "Furlough does not know this tag. Pair it and it becomes the key: nothing else lifts an anchor once it is down. Name it for the place it will live in.",
                    placeholder: "Kitchen drawer",
                    name: $draftName,
                    confirmTitle: "Pair it",
                    cancelTitle: "Not this one",
                    error: pairingError
                ) {
                    guard let scanned = pairingScanned else { return }
                    if let refusal = keep(scanned) {
                        withAnimation(.snappy) { pairingError = refusal }
                    } else {
                        pairingScanned = nil
                    }
                } onCancel: {
                    pairingScanned = nil
                }
            }
    }

    private var listFootnote: String {
        if anchor.isAnchored { return "Unanchor with your tag to change the list." }
        switch anchor.scope {
        case .chosen:
            return "Anything here is blocked while anchored. Windows and budgets still apply the rest of the time."
        case .everythingExcept:
            return "Everything not listed here is blocked while anchored. What is listed keeps its own windows and budget."
        }
    }

    private var stateCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                AnchorGlyph(isAnchored: anchor.isAnchored, size: 44)
                    .overlay {
                        if showConfirmMark {
                            AnchorConfirmMark()
                                .allowsHitTesting(false)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: anchor.isAnchored ? "Anchored" : "Free", color: anchor.isAnchored ? Ember.ember : Ember.moss)
                    Text(stateLine)
                        .emberBody(13)
                        .foregroundStyle(Ember.cream)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                AnchorToggleButton(until: timedUntil)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            if !anchor.isAnchored {
                CardDivider()
                timedRow
            }
            if TagScanner.isAvailable {
                CardDivider()
                readerRow
            }
        }
        .emberCard()
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            if anchor.isAnchored {
                lockedRow(title: "Schedule", detail: scheduleSummary)
            } else {
                settingsRow(title: "Schedule", detail: scheduleSummary) { AnchorScheduleScreen() }
            }
            CardDivider()
            settingsRow(title: "Tags", detail: tagSummary) { AnchorTagsScreen() }
            CardDivider()
            if anchor.isAnchored {
                lockedRow(title: "Scope", detail: scopeSummary)
            } else {
                settingsRow(title: "Scope", detail: scopeSummary) { AnchorScopeScreen() }
            }
            CardDivider()
            settingsRow(title: "Devices", detail: macSummary, dot: macDot) { AnchorMacScreen() }
        }
        .emberCard()
        // Checked on open so the row reflects the current state, not a stale cached one.
        .task { model.checkLink() }
    }

    private func lockedRow(title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .emberDisplaySmall(13.5)
                    .foregroundStyle(Ember.cream)
                Text(detail)
                    .emberBody(11.5)
                    .foregroundStyle(Ember.muted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Ember.faint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Unanchor with your tag to change this.")
    }

    private func settingsRow<Screen: View>(
        title: String,
        detail: String,
        dot: Color? = nil,
        @ViewBuilder screen: @escaping () -> Screen
    ) -> some View {
        NavigationLink { screen() } label: {
            HStack(spacing: 10) {
                if let dot {
                    Circle()
                        .fill(dot)
                        .frame(width: 8, height: 8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .emberDisplaySmall(13.5)
                        .foregroundStyle(Ember.cream)
                    Text(detail)
                        .emberBody(11.5)
                        .foregroundStyle(Ember.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ember.faint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var scheduleSummary: String {
        let all = anchor.schedules.sorted { ($0.minuteOfDay, $0.days.rawValue) < ($1.minuteOfDay, $1.days.rawValue) }
        guard let first = all.first else { return "No drop times" }
        guard all.count == 1 else { return "\(all.count) drop times" }
        let lift = first.liftMinuteOfDay.map { "lifts \(TimeFormat.minute($0))" } ?? "until the tag"
        return "\(TimeFormat.minute(first.minuteOfDay)) \(TimeFormat.daysInline(first.days)) · \(lift)"
    }

    private var tagSummary: String {
        guard let first = anchor.tags.first else { return "None paired" }
        return "\(first.name) · \(tagCount)"
    }

    private var scopeSummary: String {
        anchor.anchorsEverything ? "Everything except a list" : "Chosen apps"
    }

    private var macSummary: String {
        let status = model.link
        guard status.cloudAvailable else { return "Not linked · iCloud Drive is off" }
        guard status.enrolled else { return "Off the link · link this iPhone to lock your Mac too" }
        let others = model.devices.count
        return others == 0 ? "\(status.headline) · nothing else on the link yet" : "\(status.headline) · \(others) other\(others == 1 ? "" : "s")"
    }

    private var macDot: Color {
        let status = model.link
        if status.isLinked { return Ember.moss }
        return status.cloudAvailable ? Ember.amber : Ember.ember
    }

    private var stateLine: String {
        let held = anchor.heldDescription
        if anchor.isAnchored, let since = anchor.anchoredAt {
            let lift = anchor.until.map { " · lifts \(TimeFormat.clock($0))" } ?? ""
            return "\(held) since \(since.formatted(date: .omitted, time: .shortened))\(lift)"
        }
        if anchor.scope == .chosen, anchor.kinds.isEmpty { return "Nothing chosen yet" }
        if !anchor.isPaired { return "\(held) · pair a tag to enable" }
        return "\(held) · ready"
    }

    private var timedUntil: Date? {
        guard liftsBySelf else { return nil }
        return Policy.liftDate(atMinute: liftMinute, from: model.clock.now)
    }

    private var timedRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Lifts by itself")
                    .emberBody(13)
                    .foregroundStyle(Ember.cream)
                Spacer(minLength: 8)
                if liftsBySelf {
                    TimeChip(minute: liftMinute) { pickingLift = true }
                }
                Toggle("Lifts by itself", isOn: $liftsBySelf.animation(.snappy))
                    .labelsHidden()
                    .tint(Ember.ember)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Text(timedLine)
                .emberBody(11.5)
                .foregroundStyle(Ember.muted)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
    }

    private var timedLine: String {
        guard let until = timedUntil else { return "Only the tag lifts it." }
        let day = Calendar.current.isDateInToday(until) ? "today" : "tomorrow"
        return "Anchor lifts \(day) at \(TimeFormat.clock(until)), or sooner with the tag."
    }

    private var readerRow: some View {
        Button {
            Task { await listen() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "wave.3.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(readerIsUseful ? Ember.ember : Ember.muted)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(readerTitle)
                        .emberBody(13, .semibold)
                        .foregroundStyle(Ember.cream)
                    Text(readerLine)
                        .emberBody(11.5)
                        .foregroundStyle(Ember.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(listening)
    }

    private var readerIsUseful: Bool { anchor.isAnchored || anchor.canAnchor }

    private var readerTitle: String {
        if listening { return "Listening" }
        if anchor.isAnchored { return "Hold your tag up to weigh anchor" }
        if !anchor.isPaired { return "Hold a tag up to pair it" }
        if !anchor.hasSomethingToHold { return "Choose what the anchor holds" }
        return "Hold your tag up to anchor"
    }

    private var readerLine: String {
        if listening { return "Hold the top of your phone to the tag." }
        if anchor.isAnchored {
            return "Any paired tag lifts it. An unknown tag is refused while the anchor is down."
        }
        if !anchor.isPaired {
            return "Any NTAG sticker, or the tag that came with another blocking product."
        }
        if !anchor.hasSomethingToHold {
            return "A key with nothing to lock. Choose apps above and the tag anchors from here."
        }
        return "A paired tag anchors, and asks first. A tag Furlough does not know is offered as another key."
    }

    private var tagDropMessage: String {
        let lift = timedUntil.map { "It lifts at \(TimeFormat.clock($0)), or sooner with a tag." }
            ?? "Nothing but a tag lifts it."
        if let caution = anchorCaution { return "\(caution.text) \(lift)" }
        return "\(anchor.heldDescription) goes behind the tag. \(lift)"
    }

    private func listen() async {
        guard TagScanner.isAvailable, !listening else { return }
        listening = true
        defer { listening = false }
        switch await model.readTag(prompt: readerPrompt) {
        case .read(let reading): act(on: reading)
        case .failed(let why): message = why
        case .quiet: break
        }
    }

    private var readerPrompt: String {
        if anchor.isAnchored { return "Hold your iPhone to a paired tag to weigh anchor." }
        if !anchor.isPaired { return "Hold your iPhone to the tag you want to pair." }
        return "Hold your iPhone to a tag. A paired one anchors; a new one is offered as another key."
    }

    private func act(on reading: AnchorProfile.TagReading) {
        switch reading {
        case .weigh(let tag):
            if case .failed(let why) = model.weighAnchor(with: tag.id) { message = why }
        case .drop(let tag):
            droppingWithTag = tag
        case .pairFirst(let scanned), .pairAnother(let scanned):
            draftName = ""
            pairingError = nil
            pairingScanned = scanned
        case .refused(let why):
            message = why
        }
    }

    private func dropWithTag() {
        switch model.anchor(until: timedUntil) {
        case .failed(let reason): message = reason
        default: break
        }
    }

    private func keep(_ scanned: Data) -> String? {
        switch model.pair(identifier: scanned) {
        case .paired(let tag): model.renameTag(id: tag.id, to: draftName)
        case .failed(let reason): return reason
        default: break
        }
        return nil
    }

    private var appsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if anchor.kinds.isEmpty {
                Text(anchor.anchorsEverything ? "Nothing stays open." : "No apps yet.")
                    .emberBody(13)
                    .foregroundStyle(Ember.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(Array(anchor.kinds.enumerated()), id: \.offset) { _, kind in
                        TokenTile(kind: kind, size: 44)
                            .overlay(alignment: .bottomTrailing) {
                                if model.state.config.target(kind: kind)?.rule != nil {
                                    RuledBadge().offset(x: 4, y: 4)
                                }
                            }
                            .contextMenu { gridMenu(for: kind) }
                    }
                }
                .padding(12)
            }
            if !anchor.isAnchored {
                CardDivider()
                Button {
                    chooseApps()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text(chooseTitle)
                            .emberBody(13, .semibold)
                    }
                    .foregroundStyle(Ember.ember)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .emberCard()
    }

    private var tagCount: String { "\(anchor.tags.count) of \(Furlough.maxAnchorTags)" }

    private var chooseTitle: String {
        switch (anchor.scope, anchor.kinds.isEmpty) {
        case (.chosen, true): "Choose apps"
        case (.chosen, false): "Change apps"
        case (.everythingExcept, true): "Choose what stays open"
        case (.everythingExcept, false): "Change what stays open"
        }
    }

    private func chooseApps() { onChooseApps() }

    @ViewBuilder
    private func gridMenu(for kind: TargetKind) -> some View {
        if let target = model.state.config.target(kind: kind) {
            Button(target.rule == nil ? "Give it hours too" : "Open its rule", systemImage: "hourglass") {
                onOpenRule(target.id)
            }
        } else {
            Button("Give it hours too", systemImage: "hourglass") {
                onOpenRule(model.targetForRule(kind))
            }
        }
    }
}

struct AnchorFromRulesSheet: View {
    let candidates: [Target]
    let onAdd: ([UUID]) -> Void
    let onPickOthers: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>

    init(candidates: [Target], onAdd: @escaping ([UUID]) -> Void, onPickOthers: @escaping () -> Void) {
        self.candidates = candidates
        self.onAdd = onAdd
        self.onPickOthers = onPickOthers
        _selected = State(initialValue: Set(candidates.map(\.id)))
    }

    private var chosen: [Target] { candidates.filter { selected.contains($0.id) } }
    private var allChosen: Bool { selected.count == candidates.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Everything you already block. Anchored, each one is shut at any hour; free, it keeps its windows.")
                        .emberBody(13)
                        .foregroundStyle(Ember.muted)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    VStack(spacing: 0) {
                        ForEach(Array(candidates.enumerated()), id: \.element.id) { index, target in
                            if index > 0 { CardDivider() }
                            row(target)
                        }
                    }
                    .emberCard()
                    .sensoryFeedback(.selection, trigger: selected)
                    Footnote(text: summary, alignment: .center)
                        .padding(.top, 10)
                    ProminentButton(title: buttonTitle) {
                        onAdd(chosen.map(\.id))
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                    .padding(.top, 14)
                    GhostButton(title: "Choose from all apps instead", color: Ember.muted) {
                        onPickOthers()
                        dismiss()
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(EmberWall())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Already blocked")
                        .emberBody(15, .semibold)
                        .foregroundStyle(Ember.cream)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(Ember.cream)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(allChosen ? "None" : "All") {
                        withAnimation(.snappy(duration: 0.2)) {
                            selected = allChosen ? [] : Set(candidates.map(\.id))
                        }
                    }
                    .tint(Ember.cream)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Ember.ground)
    }

    private func row(_ target: Target) -> some View {
        let on = selected.contains(target.id)
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                if on { selected.remove(target.id) } else { selected.insert(target.id) }
            }
        } label: {
            HStack(spacing: 10) {
                TokenTile(kind: target.kind, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        TokenName(kind: target.kind)
                        if !target.nickname.isEmpty {
                            Text(target.nickname)
                                .emberBody(11.5)
                                .foregroundStyle(Ember.muted)
                                .lineLimit(1)
                        }
                    }
                    Text(TimeFormat.rule(target.rule))
                        .emberBody(11.5)
                        .foregroundStyle(Ember.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(on ? Ember.amber : Ember.faint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var summary: String {
        let count = chosen.count
        guard count > 0 else { return "Nothing chosen." }
        return "\(count) of \(candidates.count) will be held while anchored."
    }

    private var buttonTitle: String {
        let count = chosen.count
        guard count > 0 else { return "Add" }
        return "Add \(count) \(noun)"
    }

    private var noun: String {
        var apps = 0, sites = 0, other = 0
        for target in chosen {
            switch target.kind {
            case .application: apps += 1
            case .webDomain, .host: sites += 1
            case .category: other += 1
            }
        }
        let count = chosen.count
        return switch (apps, sites, other) {
        case (count, _, _): count == 1 ? "app" : "apps"
        case (_, count, _): count == 1 ? "site" : "sites"
        case (_, _, 0): "apps and sites"
        default: count == 1 ? "item" : "items"
        }
    }
}

struct AnchorScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [AnchorSchedule]
    @State private var message: String?
    private let original: [AnchorSchedule]

    init(schedules: [AnchorSchedule]) {
        original = schedules
        _drafts = State(initialValue: schedules)
    }

    private var effect: EffectBanner.Kind {
        if drafts == original { return .noChanges }
        if drafts.contains(where: { $0.days.isEmpty }) { return .error("Each drop needs at least one day.") }
        if drafts.contains(where: { $0.liftMinuteOfDay == $0.minuteOfDay }) { return .error("A lift has to come after its drop.") }
        if let reason = ActivityLimit.reason(schedules: drafts, in: model.state) { return .error(reason) }
        switch Policy.classify(newSchedules: drafts, against: original) {
        case .tightening:
            return .tightening
        case .loosening:
            let hours = model.state.config.anchorDelayHours
            return .loosening(model.clock.now.addingTimeInterval(TimeInterval(hours) * 3600))
        }
    }

    private var canSave: Bool {
        switch effect {
        case .noChanges, .error: false
        default: true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("At each time, on its days, the anchor drops by itself. It holds until the tag, or until the lift you give it.")
                        .emberBody(13)
                        .foregroundStyle(Ember.muted)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    VStack(spacing: 0) {
                        if drafts.isEmpty {
                            Text("No drop times yet.")
                                .emberBody(13)
                                .foregroundStyle(Ember.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                        }
                        ForEach(drafts) { draft in
                            ScheduleDraftRow(schedule: binding(for: draft)) {
                                withAnimation(.snappy) { drafts.removeAll { $0.id == draft.id } }
                            }
                            CardDivider()
                        }
                        Button {
                            withAnimation(.snappy) {
                                drafts.append(AnchorSchedule(minuteOfDay: 22 * 60, days: .weekdays))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                Text("Add a drop time")
                                    .emberBody(13, .semibold)
                            }
                            .foregroundStyle(Ember.ember)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .emberCard()
                    EffectBanner(kind: effect)
                        .padding(.top, 12)
                    ProminentButton(title: "Save") { save() }
                        .disabled(!canSave)
                        .padding(.top, 14)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(EmberWall())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Schedule")
                        .emberBody(15, .semibold)
                        .foregroundStyle(Ember.cream)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(Ember.cream)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Ember.ground)
        .alert("Schedule", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {
                message = nil
                dismiss()
            }
        } message: {
            Text(message ?? "")
        }
    }

    /// By id, not index: `ForEach($drafts)`'s positional binding goes out of range when a row
    /// removes itself while still momentarily in the tree, which crashed on the last row's
    /// remove button. An edit for a row that's gone is silently dropped instead.
    private func binding(for draft: AnchorSchedule) -> Binding<AnchorSchedule> {
        Binding(
            get: { drafts.first { $0.id == draft.id } ?? draft },
            set: { edited in
                guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
                drafts[index] = edited
            }
        )
    }

    private func save() {
        switch model.setAnchorSchedules(drafts) {
        case .unchanged, .appliedNow:
            dismiss()
        case .scheduled(let date):
            message = ProposalResult.scheduled(date).message
        }
    }
}

struct ScheduleDraftRow: View {
    @Binding var schedule: AnchorSchedule
    let onRemove: () -> Void
    @State private var editing: Edge?

    enum Edge: String, Identifiable {
        case drop, lift
        var id: String { rawValue }
    }

    private static let defaultLift = 7 * 60

    private var liftsBySelf: Binding<Bool> {
        Binding(
            get: { schedule.liftMinuteOfDay != nil },
            set: { on in schedule.liftMinuteOfDay = on ? (schedule.liftMinuteOfDay ?? Self.defaultLift) : nil }
        )
    }

    private var liftMinute: Binding<Int> {
        Binding(
            get: { schedule.liftMinuteOfDay ?? Self.defaultLift },
            set: { schedule.liftMinuteOfDay = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Drops at")
                    .emberBody(12)
                    .foregroundStyle(Ember.muted)
                TimeChip(minute: schedule.minuteOfDay) { editing = .drop }
                Spacer(minLength: 8)
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Ember.muted)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove this drop time")
            }
            DayStrip(days: $schedule.days)
            HStack(spacing: 8) {
                Text("Lifts")
                    .emberBody(12)
                    .foregroundStyle(Ember.muted)
                if let lift = schedule.liftMinuteOfDay {
                    TimeChip(minute: lift, nextDay: lift <= schedule.minuteOfDay) { editing = .lift }
                } else {
                    Text("with the tag")
                        .emberBody(12, .semibold)
                        .foregroundStyle(Ember.cream)
                }
                Spacer(minLength: 8)
                Toggle("Lifts by itself", isOn: liftsBySelf.animation(.snappy))
                    .labelsHidden()
                    .tint(Ember.ember)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .sheet(item: $editing) { edge in
            TimePickerSheet(
                title: edge == .drop ? "Drops at" : "Lifts at",
                minute: edge == .drop ? $schedule.minuteOfDay : liftMinute,
                nextDayAfter: edge == .lift ? schedule.minuteOfDay : nil
            )
        }
    }
}

struct AnchorToggleButton: View {
    @Environment(AppModel.self) private var model
    var until: Date?
    var heroStyle = false
    @State private var busy = false
    @State private var message: String?
    @State private var confirmAnchor = false

    private var anchor: AnchorProfile { model.state.config.anchor }
    private var caution: (text: String, isSevere: Bool)? { model.anchorCaution }

    var body: some View {
        Group {
            if anchor.isAnchored, heroStyle {
                Button {
                    Task { await unanchor() }
                } label: {
                    AnchoredHero()
                }
                .buttonStyle(.plain)
            } else if anchor.isAnchored {
                Button {
                    Task { await unanchor() }
                } label: {
                    Label("Unanchor", systemImage: "wave.3.right")
                        .emberBody(13, .bold)
                        .foregroundStyle(Ember.cream)
                }
                .emberGlassButton()
            } else {
                Button {
                    if caution != nil { confirmAnchor = true } else { drop() }
                } label: {
                    Text("Anchor")
                        .emberBody(13, .bold)
                        .foregroundStyle(Ember.cream)
                        .padding(.horizontal, 6)
                }
                .emberGlassButton(prominent: true, tint: Ember.ember)
                .disabled(!anchor.canAnchor)
            }
        }
        .disabled(busy)
        .confirmationDialog(
            "Anchor this?",
            isPresented: $confirmAnchor,
            titleVisibility: .visible
        ) {
            Button("Anchor anyway", role: .destructive) { drop() }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text(caution?.text ?? "")
        }
        .alert("Anchor", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func drop() {
        guard model.requiresTagToAnchor, TagScanner.isAvailable else {
            switch model.anchor(until: until) {
            case .failed(let reason): message = reason
            default: break
            }
            return
        }
        Task { await dropWithTag() }
    }

    private func dropWithTag() async {
        busy = true
        defer { busy = false }
        switch await model.anchorWithTag(until: until) {
        case .wrongTag: message = "That is not a paired tag."
        case .failed(let reason): message = reason
        default: break
        }
    }

    private func unanchor() async {
        busy = true
        defer { busy = false }
        switch await model.unanchorWithTag() {
        case .wrongTag: message = "That is not a paired tag."
        case .failed(let reason): message = reason
        default: break
        }
    }
}

struct AnchorGlyph: View {
    let isAnchored: Bool
    var size: CGFloat = 34

    var body: some View {
        let radius = size >= 44 ? Ember.tileRadiusLarge : Ember.tileRadius
        AnchorShape()
            .fill(isAnchored ? Ember.ember : Ember.muted)
            .frame(width: size * 0.52, height: size * 0.52)
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: isAnchored ? Ember.ember.opacity(0.35) : .clear, radius: 10)
    }
}

struct AnchoredHero: View {
    var size: CGFloat = 118
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var rotation: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(Ember.ember.opacity(0.28), lineWidth: 2)
                .frame(width: size * 1.55, height: size * 1.55)
            Circle()
                .trim(from: 0, to: 0.22)
                .stroke(Ember.ember, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: size * 1.55, height: size * 1.55)
                .rotationEffect(.degrees(rotation))
            AnchorShape()
                .fill(Ember.ember)
                .frame(width: size * 0.62, height: size * 0.62)
                .shadow(color: Ember.ember.opacity(0.4), radius: 18)
        }
        .scaleEffect(appeared ? 1 : 0.5)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { appeared = true }
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { rotation = 360 }
        }
    }
}

enum AnchorConfirmSound {
    static let id: SystemSoundID = {
        var soundID: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: "anchor-confirm", withExtension: "wav") {
            AudioServicesCreateSystemSoundID(url as CFURL, &soundID)
        }
        return soundID
    }()
}

struct AnchorConfirmMark: View {
    @State private var ringScale: CGFloat = 0.6
    @State private var opacity: Double = 0
    @State private var checkTrim: CGFloat = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(Ember.ground)
            Circle()
                .stroke(Ember.ember, lineWidth: 2.5)
            AnchorCheckmark()
                .trim(from: 0, to: checkTrim)
                .stroke(Ember.ember, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .padding(11)
        }
        .scaleEffect(ringScale)
        .opacity(opacity)
        .clipShape(Circle())
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 1)) {
                ringScale = 1
                opacity = 1
            }
            withAnimation(.easeOut(duration: 0.22).delay(0.1)) {
                checkTrim = 1
            }
            withAnimation(.easeIn(duration: 0.25).delay(0.55)) {
                opacity = 0
                ringScale = 0.92
            }
        }
    }
}

private struct AnchorCheckmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.width * 0.4, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.18))
        return path
    }
}
