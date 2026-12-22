import SwiftUI

// Covers the window where FamilyControls reports "not determined" after a cold start, which
// used to flash onboarding before Home. Draws no wall of its own — the root's wall stays put
// underneath so the dissolve only moves the hourglass and name.
struct LaunchView: View {
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 30) {
            LivingHourglass(state: .launching)
                .compositingGroup()
                .frame(width: 106, height: 140)
                .shadow(color: Ember.amber.opacity(0.45), radius: 24)
            Eyebrow(text: "Furlough", color: Ember.amber)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.easeOut(duration: Launch.rise)) { appeared = true }
        }
    }
}

enum Launch {
    static let rise: TimeInterval = 0.45
    static let hold: Duration = .seconds(1)
    static let patience: Duration = .seconds(2)
    static let dissolve: TimeInterval = 0.55
}

extension HourglassState {
    static let launching = HourglassState(
        sandLevel: 0.62, moundLevel: 0.38, isRunning: true, glow: Ember.amber, glowStrength: 0.6, pulse: .slow
    )
}
