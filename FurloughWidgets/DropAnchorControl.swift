import AppIntents
import SwiftUI
import WidgetKit

struct DropAnchorControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Furlough.anchorControlKind, provider: Provider()) { anchored in
            ControlWidgetButton(action: DropAnchorIntent()) {
                Label(anchored ? "Anchored" : "Drop Anchor", image: "anchor")
            }
            .tint(anchored ? Ember.ember : Ember.amber)
        }
        .displayName("Drop Anchor")
        .description("Locks everything the Anchor holds. Only the paired tag lifts it.")
    }

    struct Provider: ControlValueProvider {
        let previewValue = false

        func currentValue() async throws -> Bool {
            let state = SharedStore.load()
            return state.config.anchor.isHolding(at: state.now)
        }
    }
}
