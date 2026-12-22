import SwiftUI

enum Ember {
    static let ground = Color(hex: 0x0F0D0B)
    static let ember = Color(hex: 0xE5563D)
    static let amber = Color(hex: 0xF59E4A)
    static let cream = Color(hex: 0xF5EFE6)
    static let muted = Color(hex: 0xB8AFA3)
    static let faint = Color(hex: 0x90877B)
    static let moss = Color(hex: 0x7BC96F)
    static let pending = Color(hex: 0xF2B544)
    static let sandLight = Color(hex: 0xFFD59A)
    static let cardFill = Color.white.opacity(0.06)
    static let cardBorder = Color.white.opacity(0.12)
    static let cardRadius: CGFloat = 20
    static let tileRadius: CGFloat = 9
    static let tileRadiusLarge: CGFloat = 13
    static let pageMaxWidth: CGFloat = 700

    static let sliderFill = LinearGradient(colors: [ember, amber], startPoint: .leading, endPoint: .trailing)
    static let sandStops: [Gradient.Stop] = [
        .init(color: sandLight, location: 0), .init(color: amber, location: 0.55), .init(color: ember, location: 1),
    ]
    static let sand = LinearGradient(stops: sandStops, startPoint: .top, endPoint: .bottom)
}

enum EmberFont {
    static func display(_ size: CGFloat) -> Font { .custom("BricolageGrotesque72pt-Bold", size: size) }
    static func displaySmall(_ size: CGFloat) -> Font { .custom("BricolageGrotesque24pt-SemiBold", size: size) }
    static func body(_ size: CGFloat, _ weight: BodyWeight = .regular) -> Font { .custom(weight.postScriptName, size: size) }
    static func numerals(_ size: CGFloat) -> Font { .custom("GeistMono-Medium", size: size) }
    static func mono(_ size: CGFloat) -> Font { .custom("GeistMono-Regular", size: size) }
    static func label(_ size: CGFloat) -> Font { .custom("Onest-Bold", size: size) }

    enum BodyWeight {
        case regular, medium, semibold, bold
        var postScriptName: String {
            switch self {
            case .regular: "Onest-Regular"
            case .medium: "Onest-Medium"
            case .semibold: "Onest-SemiBold"
            case .bold: "Onest-Bold"
            }
        }
    }
}

extension View {
    func emberDisplay(_ size: CGFloat) -> some View {
        font(EmberFont.display(size)).tracking(-0.025 * size)
    }

    func emberDisplaySmall(_ size: CGFloat) -> some View {
        font(EmberFont.displaySmall(size)).tracking(-0.01 * size)
    }

    func emberNumerals(_ size: CGFloat) -> some View {
        font(EmberFont.numerals(size)).monospacedDigit().tracking(-0.02 * size).foregroundStyle(Ember.cream)
    }

    func emberBody(_ size: CGFloat, _ weight: EmberFont.BodyWeight = .regular) -> some View {
        font(EmberFont.body(size, weight))
    }

    func emberCard() -> some View {
        background(Ember.cardFill, in: RoundedRectangle(cornerRadius: Ember.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Ember.cardRadius, style: .continuous)
                    .strokeBorder(Ember.cardBorder, lineWidth: 1)
            )
    }

    func emberPageWidth() -> some View {
        frame(maxWidth: Ember.pageMaxWidth)
            .frame(maxWidth: .infinity)
    }
}

struct Eyebrow: View {
    var text: String
    var color: Color = Ember.faint
    var size: CGFloat = 10

    var body: some View {
        Text(text.uppercased())
            .font(EmberFont.label(size))
            .tracking(0.13 * size)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct EmberWall: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            ZStack {
                Ember.ground
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                    let center = emberCenter(at: context.date.timeIntervalSinceReferenceDate)
                    glow(color: Ember.ember.opacity(0.6), radiusX: 0.58 * width, radiusY: 0.35 * height, fade: 0.62)
                        .position(x: center.x * width, y: center.y * height)
                }
                glow(color: Ember.amber.opacity(0.14), radiusX: 0.60 * width, radiusY: 0.40 * height, fade: 0.60)
                    .position(x: 0.90 * width, y: -0.04 * height)
                Image("Noise")
                    .resizable(resizingMode: .tile)
                    .opacity(0.07)
                    .blendMode(.overlay)
            }
            .compositingGroup()
        }
        .ignoresSafeArea()
    }

    private func emberCenter(at phase: TimeInterval) -> CGPoint {
        guard !reduceMotion else { return CGPoint(x: 0.28, y: 1.04) }
        let angle = phase / 103 * 2 * .pi + 0.18 * sin(phase / 32 * 2 * .pi)
        let reach = 0.86 + 0.20 * sin(phase / 41 * 2 * .pi)
        return CGPoint(
            x: 0.5 + 0.70 * reach * cos(angle),
            y: 0.5 + 0.56 * reach * sin(angle)
        )
    }

    private func glow(color: Color, radiusX: CGFloat, radiusY: CGFloat, fade: CGFloat) -> some View {
        RadialGradient(
            stops: [.init(color: color, location: 0), .init(color: .clear, location: fade)],
            center: .center, startRadius: 0, endRadius: radiusX
        )
        .frame(width: 2 * radiusX, height: 2 * radiusX)
        .scaleEffect(x: 1, y: radiusX > 0 ? radiusY / radiusX : 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
