import SwiftUI

@MainActor
@Observable
final class MacMenuRoute {
    enum Request: Equatable {
        case addApplication
        case addWebsite
        case visualizeWindows
        case dropAnchor
    }

    var request: Request?
    var half: Half = .rules
    var hasRuleOpen = false
}

struct AnchorMenuItems: View {
    let route: MacMenuRoute
    /// Handed over rather than read from the environment: menu commands inherit no window's
    /// environment, so an `@Environment` lookup here would find nothing.
    let model: MacModel

    var body: some View {
        let refusal = model.dropRefusal
        Button("Drop Anchor") { route.request = .dropAnchor }
            .keyboardShortcut("d")
            .disabled(refusal != nil)
            .help(refusal?.message ?? "Locks everything the Anchor holds. Only your iPhone's tag lifts it.")
        if let refusal {
            Text(firstSentence(of: refusal.message))
        }
    }

    private func firstSentence(of message: String) -> String {
        guard let end = message.firstIndex(of: ".") else { return message }
        return String(message[...end])
    }
}

struct RulesMenuItems: View {
    let route: MacMenuRoute

    var body: some View {
        Button("Add Application…") { route.request = .addApplication }
            .keyboardShortcut("n")
        Button("Add Website…") { route.request = .addWebsite }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        Divider()
        Button("Visualize Windows…") { route.request = .visualizeWindows }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(!route.hasRuleOpen)
            .help(route.hasRuleOpen ? "The week as a grid." : "Open a rule first.")
    }
}

struct HalfMenuItems: View {
    let route: MacMenuRoute

    var body: some View {
        Toggle("Rules", isOn: showing(.rules))
            .keyboardShortcut("1", modifiers: .command)
        Toggle("The Anchor", isOn: showing(.anchor))
            .keyboardShortcut("2", modifiers: .command)
    }

    private func showing(_ half: Half) -> Binding<Bool> {
        Binding(get: { route.half == half }, set: { if $0 { route.half = half } })
    }
}
