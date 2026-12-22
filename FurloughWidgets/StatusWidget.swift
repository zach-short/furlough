import AppIntents
import SwiftUI
import WidgetKit

struct StatusEntry: TimelineEntry {
    let date: Date
    let summary: Policy.Summary
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(
            date: .now,
            summary: Policy.Summary(openNames: ["Instagram"], openUntil: .now.addingTimeInterval(3600), blockedCount: 3)
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        let state = SharedStore.load()
        completion(StatusEntry(date: .now, summary: Policy.summary(state: state, now: .now, zone: state.zone(now: .now))))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let state = SharedStore.load()
        let clock = state.clock()
        var entries: [StatusEntry] = []
        var cursor = clock.now
        let horizon = cursor.addingTimeInterval(36 * 3600)
        while entries.count < 200, cursor < horizon {
            let zone = state.zone(now: cursor)
            let summary = Policy.summary(state: state, now: cursor, zone: zone)
            entries.append(StatusEntry(date: clock.device(cursor), summary: summary.shifted(by: clock.drift)))
            let config = Policy.effectiveConfig(state, now: cursor)
            let next = Policy.nextTransition(config: config, after: cursor, zone: zone)
            guard next > cursor else { break }
            let draining = summary.openUntil != nil || !summary.allDayNames.isEmpty
            let step = draining ? min(next, cursor.addingTimeInterval(180)) : next
            cursor = step == next ? next.addingTimeInterval(1) : step
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}


struct StatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: StatusEntry

    private var enlarged: Bool { !showsBackground }

    var body: some View {
        if family == .accessoryRectangular {
            accessory
                .containerBackground(.clear, for: .widget)
        } else {
            home
                .containerBackground(for: .widget) { EmberWall() }
        }
    }

    private var home: some View {
        homeText
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottomTrailing) {
                HourglassView(state: glass)
                    .frame(width: enlarged ? 42 : 30, height: enlarged ? 56 : 40)
            }
            .overlay(alignment: .topTrailing) {
                if family == .systemMedium, entry.summary.canDropAnchor {
                    Button(intent: DropAnchorIntent()) {
                        HStack(spacing: 5) {
                            Image("anchor")
                                .font(.system(size: 10, weight: .bold))
                            Text("Anchor")
                                .emberBody(11, .bold)
                        }
                        .foregroundStyle(Ember.cream)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Ember.ember.opacity(0.85), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
    }

    private var homeText: some View {
        let summary = entry.summary
        let windowOpen = summary.openUntil.map { $0 > entry.date && !summary.openNames.isEmpty } ?? false
        let allDayOnly = !windowOpen && summary.nextOpenAt == nil && !summary.allDayNames.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if windowOpen, let until = summary.openUntil {
                Eyebrow(text: "Open now", color: Ember.amber, size: eyebrowSize)
                name(headline(summary.openNames))
                Text(timerInterval: entry.date...until, countsDown: true)
                    .emberNumerals(numeralSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 4)
                detail("until \(until.formatted(date: .omitted, time: .shortened))")
            } else if let next = summary.nextOpenAt {
                Eyebrow(text: nextEyebrow(next), color: Ember.amber, size: eyebrowSize)
                name(headline(summary.nextOpenNames))
                Text(next.formatted(date: .omitted, time: .shortened))
                    .emberNumerals(numeralSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 4)
                if let budget = summary.nextOpenBudgetMinutes {
                    detail("\(TimeFormat.budget(budget)) budget")
                } else {
                    detail("\(summary.blockedCount) blocked")
                }
            } else if allDayOnly {
                Eyebrow(text: "Open all day", color: Ember.moss, size: eyebrowSize)
                name(headline(summary.allDayNames))
                detail("budget resets at midnight")
            } else if summary.isEmpty {
                Eyebrow(text: "Furlough", color: Ember.amber, size: eyebrowSize)
                name("Nothing managed")
                detail("Open Furlough to add apps.")
            } else {
                Eyebrow(text: "Blocked", color: Ember.muted, size: eyebrowSize)
                name("All blocked")
                detail("\(summary.blockedCount) blocked all day")
            }
            Spacer(minLength: 0)
            Group {
                if !summary.allDayNames.isEmpty, !allDayOnly, !enlarged {
                    Text("\(headline(summary.allDayNames)) open all day")
                        .emberBody(10.5, .semibold)
                        .foregroundStyle(Ember.moss)
                        .lineLimit(1)
                }
                if summary.isAnchored {
                    Text(anchoredLine(summary))
                        .emberBody(enlarged ? 13 : 10.5, .semibold)
                        .foregroundStyle(Ember.ember)
                }
                if summary.pendingCount > 0, !enlarged {
                    Text("\(summary.pendingCount) change\(summary.pendingCount == 1 ? "" : "s") pending")
                        .emberBody(10.5, .semibold)
                        .foregroundStyle(Ember.pending)
                }
            }
            .padding(.trailing, enlarged ? 48 : 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Sizes

    private var eyebrowSize: CGFloat { enlarged ? 12 : 10 }
    private var numeralSize: CGFloat { enlarged ? 36 : 22 }
    private var nameSize: CGFloat { enlarged ? 24 : 15 }
    private var detailSize: CGFloat { enlarged ? 13.5 : 11 }

    private var glass: HourglassState {
        var state = HourglassState.of(entry.summary, now: entry.date)
        guard renderingMode == .vibrant else { return state }
        state.glass = .cream
        state.glow = nil
        return state
    }

    private var accessory: some View {
        let summary = entry.summary
        return VStack(alignment: .leading, spacing: 1) {
            if let until = summary.openUntil, !summary.openNames.isEmpty, until > entry.date {
                Text(headline(summary.openNames))
                    .font(EmberFont.displaySmall(14))
                    .lineLimit(1)
                Text(timerInterval: entry.date...until, countsDown: true)
                    .font(EmberFont.numerals(16))
                    .monospacedDigit()
                Text("until \(until.formatted(date: .omitted, time: .shortened))")
                    .font(EmberFont.body(11))
            } else if let next = summary.nextOpenAt {
                Text(headline(summary.nextOpenNames))
                    .font(EmberFont.displaySmall(14))
                    .lineLimit(1)
                Text(accessoryNext(next))
                    .font(EmberFont.numerals(14))
                    .monospacedDigit()
            } else if !summary.allDayNames.isEmpty {
                Text(headline(summary.allDayNames))
                    .font(EmberFont.displaySmall(14))
                    .lineLimit(1)
                Text("open all day")
                    .font(EmberFont.body(11))
            } else {
                Text("Furlough")
                    .font(EmberFont.displaySmall(14))
                Text(summary.isEmpty ? "Nothing managed" : "All blocked")
                    .font(EmberFont.body(11))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .emberDisplay(nameSize)
            .foregroundStyle(Ember.cream)
            .lineLimit(family == .systemSmall ? 1 : 2)
            .minimumScaleFactor(enlarged ? 0.7 : 1)
            .padding(.top, 3)
    }

    private func headline(_ names: [String]) -> String {
        let shown = family == .systemSmall ? 1 : 2
        let lead = names.prefix(shown).joined(separator: ", ")
        let rest = names.count - min(names.count, shown)
        return rest > 0 ? "\(lead) +\(rest)" : lead
    }

    private func anchoredLine(_ summary: Policy.Summary) -> String {
        AnchorText.line(
            everything: summary.anchorsEverything,
            count: summary.anchoredCount,
            until: summary.anchorUntil
        )
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .emberBody(detailSize)
            .foregroundStyle(Ember.muted)
            .lineLimit(1)
            .minimumScaleFactor(enlarged ? 0.8 : 1)
            .padding(.top, 2)
    }

    private func nextDay(_ date: Date) -> String? {
        if Calendar.current.isDateInToday(date) { return nil }
        if Calendar.current.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func nextEyebrow(_ date: Date) -> String {
        nextDay(date).map { "Next · \($0)" } ?? "Next"
    }

    private func accessoryNext(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return nextDay(date).map { "\($0) \(time)" } ?? "opens \(time)"
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FurloughStatus", provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Furlough")
        .description("What is open now and when the next window starts.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
