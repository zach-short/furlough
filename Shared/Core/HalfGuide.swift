import Foundation

struct HalfGuide {
    struct Step: Identifiable {
        var title: String
        var detail: String
        var footnote: String?
        var kinds: [TargetKind] = []
        var isDone: Bool
        var id: String { title }
    }

    var half: Half
    var steps: [Step]

    var live: Int? { steps.firstIndex { !$0.isDone } }
    var isRunning: Bool { live != nil }
    var footnote: String? { live.flatMap { steps[$0].footnote } }

    var title: String {
        switch half {
        case .rules: "Setting up Rules"
        case .anchor: "Setting up the Anchor"
        }
    }
}

#if os(macOS)
extension HalfGuide {
    static func macRules(config: Config, finished: Bool) -> HalfGuide {
        HalfGuide(half: .rules, steps: [
            Step(
                title: "Pick the apps that eat your day",
                detail: "Any app on this Mac, and websites by name. The + button offers both.",
                footnote: "A website is held in Safari and the Chromium browsers straight away, and everywhere else once the web filter is on.",
                isDone: !config.targets.isEmpty
            ),
            Step(
                title: "Give the first one a rule",
                detail: "Allowed windows and a minute budget — the same every day, or different at weekends.",
                footnote: "Adding an app enforces nothing on its own. Saving its first rule is what starts it.",
                isDone: config.targets.contains { $0.rule != nil }
            ),
            Step(
                title: "Read your list",
                detail: "Everything you manage, grouped by when it next opens: open now, later today, tomorrow.",
                footnote: "Tightening a rule applies at once. Anything that hands time back waits, and you can cancel it while it does.",
                isDone: finished
            ),
        ])
    }

    static func macAnchor(config: Config, finished: Bool, hasKey: Bool) -> HalfGuide {
        let anchor = config.anchor
        return HalfGuide(half: .anchor, steps: [
            Step(
                title: "Link this Mac and your iPhone",
                detail: "This Mac has no tag reader, so an iPhone's tag is the only key. Put both on the link under Settings > Devices, and a drop here locks there too.",
                footnote: "The link rides on your own iCloud. Each device is asked before it joins, and any can be taken off — except while the anchor is down.",
                isDone: hasKey
            ),
            Step(
                title: "Choose what it holds",
                detail: "A list you lock, or every app on this Mac with a few left open.",
                footnote: "No delay applies to the Anchor. Dropping it only ever takes things away.",
                isDone: anchor.hasSomethingToHold
            ),
            Step(
                title: "Drop it",
                detail: anchor.hasSomethingToHold
                    ? "One click, and it locks your iPhone too. Out of reach: \(anchor.heldDescription)."
                    : "One click, and it locks your iPhone too. What you chose goes out of reach.",
                footnote: "Only your iPhone's tag lifts it, there and here. Furlough has no unblock button, and this is the half that means it.",
                isDone: finished
            ),
        ])
    }
}
#endif
