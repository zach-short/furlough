// Draws the app icon from the app's own hourglass: the same paths, the same geometry and the
// same colours `HourglassView` puts on the phone, taken through `HourglassStill` so Core
// Graphics can draw them here on a Mac with no phone in the loop. The icon that came before
// was a picture of an hourglass generated elsewhere; this one is the hourglass.
//
//   swiftc -parse-as-library -O scripts/make-icon.swift \
//     Shared/UI/Hourglass.swift Shared/UI/HourglassGeometry.swift Shared/UI/HourglassStill.swift \
//     Shared/UI/Theme.swift Shared/UI/AnchorMark.swift \
//     $(ls Shared/Core/*.swift | grep -v ShieldReconciler) -o /tmp/make-icon
//   /tmp/make-icon out.png [mode] [wall] [size]
//
// `mode` is which glass to show (see `states`), `wall` the ground behind it, `size` the edge in
// pixels. The defaults are what ships.
//
// Under 40 px it draws a chip instead (`chip`): the same hourglass in whole pixels, for the
// Mac's 16 and 32, where the drawing has too few pixels to be one. Everything from 64 up is
// the drawing, unchanged.
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@main
enum MakeIcon {
    static let states: [String: HourglassState] = [
        "running": HourglassState(
            sandLevel: 0.56, moundLevel: 0.44, isRunning: true, glow: Ember.amber, glowStrength: 0.8
        ),
        "open": .open(level: 0.56, warned: false),
        "warned": .open(level: 0.25, warned: true),
        "anchored": .anchored,
        "soon": .comingSoon(inMinutes: 30),
        "used": .usedUp,
    ]

    static func main() {
        let args = CommandLine.arguments
        let out = args.count > 1 ? args[1] : "icon-1024.png"
        let mode = args.count > 2 ? args[2] : "running"
        let wall = args.count > 3 ? args[3] : "pool"
        let size = args.count > 4 ? (Double(args[4]) ?? 1024) : 1024
        guard let state = states[mode] else {
            print("unknown mode \(mode); one of \(states.keys.sorted().joined(separator: ", "))")
            exit(1)
        }
        let small = size < chipBelow
        guard let image = small ? chip(state, size: size) : render(state, wall: wall, size: size),
              write(image, to: out)
        else {
            print("could not render")
            exit(1)
        }
        print("wrote \(out) (\(Int(size))px, \(mode)\(small ? " as a chip" : " on \(wall)"))")
    }

    static let chipBelow = 40.0

    static func render(_ state: HourglassState, wall: String, size: Double) -> CGImage? {
        let side = Int(size.rounded())
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: size)
        context.scaleBy(x: 1, y: -1)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)

        fill(context, rect, Ember.ground)
        switch wall {
        case "room":
            glow(context, Ember.ember.opacity(0.6), at: CGPoint(x: 0.28, y: 1.04), rx: 0.58, ry: 0.35, fade: 0.62, in: rect)
            glow(context, Ember.amber.opacity(0.14), at: CGPoint(x: 0.90, y: -0.04), rx: 0.60, ry: 0.40, fade: 0.60, in: rect)
        default:
            glow(context, Ember.ember.opacity(0.52), at: CGPoint(x: 0.5, y: 0.92), rx: 0.62, ry: 0.40, fade: 0.72, in: rect)
            glow(context, Ember.amber.opacity(0.10), at: CGPoint(x: 0.5, y: 0.06), rx: 0.62, ry: 0.42, fade: 0.70, in: rect)
        }

        let width = size * 0.56
        let height = width * 160 / 120
        HourglassStill.draw(state, in: context, rect: CGRect(
            x: (size - width) / 2, y: (size - height) / 2, width: width, height: height
        ))
        return context.makeImage()
    }

    // MARK: - The chip

    static func chip(_ state: HourglassState, size: Double) -> CGImage? {
        let side = Int(size.rounded())
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: size)
        context.scaleBy(x: 1, y: -1)
        let unit = size / 16

        let cx = 8.0, top = 3.0, waist = 8.0, base = 13.0, half = 5.0

        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
            let x0 = (x * unit).rounded(), y0 = (y * unit).rounded()
            return CGRect(
                x: x0, y: y0,
                width: max(1, ((x + w) * unit).rounded() - x0),
                height: max(1, ((y + h) * unit).rounded() - y0)
            )
        }
        func wedge(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGPath {
            let path = CGMutablePath()
            path.move(to: a)
            path.addLine(to: b)
            path.addLine(to: c)
            path.closeSubpath()
            return path
        }
        func halfWidth(_ y: Double) -> Double { half * (waist - y) / (waist - top) }

        let rim = unit >= 2

        fill(context, CGRect(x: 0, y: 0, width: size, height: size), Ember.ground)

        let body = CGMutablePath()
        body.addPath(wedge(at(cx - half, top), at(cx + half, top), at(cx, waist)))
        body.addPath(wedge(at(cx - half, base), at(cx + half, base), at(cx, waist)))
        fill(context, body, chipBody(state.glass, rim: rim))

        let sandEdge = lerp(
            HourglassGeometry.topEdge(level: state.sandLevel),
            from: (HourglassGeometry.lid, HourglassGeometry.neckTop), to: (top, waist)
        )
        let moundPeak = lerp(
            HourglassGeometry.peak(level: state.moundLevel),
            from: (HourglassGeometry.neckBottom, HourglassGeometry.floor), to: (waist, base)
        )

        if state.sandLevel > 0.002 {
            let w = halfWidth(sandEdge)
            linear(
                context, in: wedge(at(cx - w, sandEdge), at(cx + w, sandEdge), at(cx, waist)),
                stops: state.sand.stops, from: at(cx, top), to: at(cx, base)
            )
        }

        if state.isRunning || state.isFrozen {
            let w = max(1, (unit * 0.6).rounded())
            let y0 = ((waist - 0.8) * unit).rounded()
            let y1 = max(y0 + 1, (moundPeak * unit).rounded())
            fill(
                context,
                CGRect(x: (cx * unit).rounded() - w / 2, y: y0, width: w, height: y1 - y0),
                Ember.sandLight.opacity(0.8)
            )
        }

        if state.moundLevel > 0.002 {
            linear(
                context, in: wedge(at(cx - half * 0.95, base), at(cx + half * 0.95, base), at(cx, moundPeak)),
                stops: state.mound.stops, from: at(cx, top), to: at(cx, base)
            )
        }

        if rim {
            stroke(context, body, state.glass.strokeStops.last?.color ?? .white, width: (unit * 0.55).rounded())
        }

        let cap = state.glass.capColor.opacity(state.glass.capOpacity)
        fill(context, bar(cx - half - 0.4, top - 1.3, 2 * half + 0.8, 1.4), cap)
        fill(context, bar(cx - half - 0.4, base - 0.1, 2 * half + 0.8, 1.4), cap)
        return context.makeImage()
    }

    private static func chipBody(_ glass: HourglassState.Glass, rim: Bool) -> Color {
        let weight = rim ? 1.0 : 1.9
        return switch glass {
        case .cream, .dim, .grey: .white.opacity(0.11 * weight)
        case .amber: Ember.amber.opacity(0.20 * weight)
        case .pending: Ember.pending.opacity(0.17 * weight)
        case .ink: .black.opacity(0.11 * weight)
        }
    }

    private static func lerp(_ value: Double, from: (Double, Double), to: (Double, Double)) -> Double {
        let share = (value - from.0) / (from.1 - from.0)
        return to.0 + (to.1 - to.0) * min(1, max(0, share))
    }

    // MARK: - Paint

    private static func cgColor(_ color: Color) -> CGColor {
        color.resolve(in: EnvironmentValues()).cgColor
    }

    private static func fill(_ context: CGContext, _ rect: CGRect, _ color: Color) {
        context.setFillColor(cgColor(color))
        context.fill(rect)
    }

    private static func fill(_ context: CGContext, _ path: CGPath, _ color: Color) {
        context.saveGState()
        context.addPath(path)
        context.setFillColor(cgColor(color))
        context.fillPath()
        context.restoreGState()
    }

    private static func stroke(_ context: CGContext, _ path: CGPath, _ color: Color, width: Double) {
        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(cgColor(color))
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }

    private static func linear(
        _ context: CGContext, in path: CGPath, stops: [Gradient.Stop], from: CGPoint, to: CGPoint
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: stops.map { cgColor($0.color) } as CFArray,
            locations: stops.map(\.location)
        ) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(
            gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()
    }

    private static func glow(
        _ context: CGContext, _ color: Color, at center: CGPoint,
        rx: Double, ry: Double, fade: Double, in rect: CGRect
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [cgColor(color), cgColor(color.opacity(0))] as CFArray,
            locations: [0, fade]
        ) else { return }
        context.saveGState()
        context.translateBy(x: center.x * rect.width, y: center.y * rect.height)
        context.scaleBy(x: 1, y: ry / rx)
        let radius = rx * rect.width
        context.drawRadialGradient(
            gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: []
        )
        context.restoreGState()
    }

    private static func write(_ image: CGImage, to path: String) -> Bool {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let destination = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }
}
