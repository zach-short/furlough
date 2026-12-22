import AppIntents
import Foundation

struct WhatsOpenIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Open"
    static let description = IntentDescription(
        "Says what Furlough is letting through right now, and when the next thing opens.",
        categoryName: "Status",
        searchKeywords: ["open", "blocked", "status", "anchor", "time left"]
    )
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let state = SharedStore.load()
        let now = state.clock().now
        let sentence = StatusSpeech.sentence(
            Policy.summary(state: state, now: now, zone: state.zone(now: now)),
            hasTargets: !state.config.targets.isEmpty,
            now: now
        )
        return .result(value: sentence, dialog: "\(sentence)")
    }
}
