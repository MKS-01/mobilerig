import MobileRigStream
import SwiftUI

/// The hardware around the screen: the real device's art when this Mac has it, else a body drawn for
/// its family. Sizes are fractions of the screen's short side, so it keeps its proportions at any size.
struct DeviceBody: Equatable {
    enum Camera { case none, island, notch, punchHole }

    /// The picture's size; before there is one, a phone's.
    let picture: CGSize
    let screenRadius: Double
    let bezel: Double
    let camera: Camera
    let isIOS: Bool
    private let art: DeviceArt?
    private let name: String
    private let hasPicture: Bool
    private let isPhone: Bool
    /// Extra body above and below the screen, on an iPhone with a Home button.
    private let chin: Double

    private static let band = 0.014

    init(picture: CGSize, name: String?, isIOS: Bool) {
        hasPicture = picture != .zero
        let name = name ?? ""
        art = DeviceArt.find(name: name, isIOS: isIOS, picture: picture)
        let picture = hasPicture ? picture : art?.pixels ?? CGSize(width: 720, height: 1600)
        self.name = name
        self.picture = picture
        self.isIOS = isIOS
        let shape = max(picture.width, picture.height) / min(picture.width, picture.height)
        // The iPhone Duo is short and wide while folded.
        isPhone = shape > 1.7 || (name.contains("iPhone Duo") && shape > 1.44)
        let hasHomeButton = isPhone && name.contains(/iPhone (SE|[678])\b/)
        chin = hasHomeButton ? 0.2 : 0
        if !isPhone { // a tablet, or a foldable that is open
            (screenRadius, bezel, camera) = (0.035, 0.045, .none)
        } else if hasHomeButton {
            (screenRadius, bezel, camera) = (0, 0.05, .none)
        } else if isIOS {
            // Xcode's simulator profiles say which is which; anything newer gets the island.
            let hasNotch = name.contains(/iPhone (X|1[1-3]|14(?! Pro)|1[67]e)/)
            (screenRadius, bezel, camera) = hasNotch ? (0.121, 0.045, .notch) : (0.15, 0.036, .island)
        } else {
            let hasHole = name.contains(/Pixel ([6-9]|[1-9]\d)/)
            (screenRadius, bezel, camera) = (0.095, 0.036, hasHole ? .punchHole : .none)
        }
    }

    /// The same device turned on its side: its body can be shown turning.
    func isTurn(of other: DeviceBody) -> Bool {
        hasPicture && other.hasPicture && name == other.name && picture.width != picture.height
            && picture == CGSize(width: other.picture.height, height: other.picture.width)
    }

    var isLandscape: Bool { picture.width > picture.height }

    /// Not the same as a wide picture: the open iPhone Duo is wide while upright.
    var isOnItsSide: Bool { isLandscape != (isIOS && !isPhone && name.contains("iPhone Duo")) }

    /// The body when its screen's short side is this long.
    func size(shortSide: Double) -> CGSize {
        CGSize(width: size.width * shortSide / self.shortSide, height: size.height * shortSide / self.shortSide)
    }

    /// Takes the points off the screen's square corners that would stick out past a round body. The
    /// bezel draws the curve that shows.
    func cornerClip(screen: CGRect) -> RectangleCornerRadii {
        let short = min(screen.width, screen.height)
        guard let art else {
            let radius = screenRadius > 0.1 ? short * 0.07 : 0
            return RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
        }
        let unit = short / min(art.screen.width, art.screen.height)
        // Half the curve is past the body and well inside the bezel. A nearly square corner is left alone.
        let c = art.corners.map { $0 < 15 ? 0 : $0 * unit / 2 }
        return isTurned
            ? RectangleCornerRadii(topLeading: c[1], bottomLeading: c[0], bottomTrailing: c[3], topTrailing: c[2])
            : RectangleCornerRadii(topLeading: c[0], bottomLeading: c[3], bottomTrailing: c[2], topTrailing: c[1])
    }

    private var edge: Double { bezel + Self.band }
    private var shortSide: Double { min(picture.width, picture.height) }
    /// Lying on its side, with its top to the left.
    private var isTurned: Bool {
        if let art { return isLandscape != (art.screen.width > art.screen.height) }
        return isPhone && isLandscape
    }

    /// The body past the screen on each side, for a screen drawn at the picture's own size.
    private var insets: NSEdgeInsets {
        var upright = NSEdgeInsets(
            top: (edge + chin) * shortSide, left: edge * shortSide, bottom: (edge + chin) * shortSide, right: edge * shortSide)
        if let art {
            let unit = shortSide / min(art.screen.width, art.screen.height)
            upright = NSEdgeInsets(
                top: art.screen.minY * unit, left: art.screen.minX * unit,
                bottom: (art.size.height - art.screen.maxY) * unit, right: (art.size.width - art.screen.maxX) * unit)
        }
        return isTurned
            ? NSEdgeInsets(top: upright.right, left: upright.top, bottom: upright.left, right: upright.bottom) : upright
    }

    /// The whole body for a screen drawn at the picture's own size.
    private var size: CGSize {
        CGSize(width: picture.width + insets.left + insets.right, height: picture.height + insets.top + insets.bottom)
    }

    /// The largest body that fits, centred, and the screen inside it.
    func layout(in bounds: CGRect) -> (body: CGRect, screen: CGRect) {
        let body = ScreenGeometry.pictureRect(picture: size, in: bounds)
        let scale = body.width / size.width
        return (body, CGRect(
            x: body.minX + insets.left * scale, y: body.minY + insets.top * scale,
            width: picture.width * scale, height: picture.height * scale))
    }

    /// Corner radius of the body, for a screen with this short side.
    private func radius(unit: Double) -> Double { ((chin > 0 ? 0.09 : screenRadius) + edge) * unit }

    /// The body's outline.
    func outline(in bounds: CGRect) -> Path {
        let (body, screen) = layout(in: bounds)
        guard let art else {
            return Path(roundedRect: body, cornerRadius: radius(unit: min(screen.width, screen.height)), style: .continuous)
        }
        let unit = (isTurned ? body.height : body.width) / art.size.width
        let rect = isTurned
            ? CGRect(x: art.body.minY, y: art.size.width - art.body.maxX, width: art.body.height, height: art.body.width)
            : art.body
        // A point inside the art, so its black never shows past it.
        let shape = CGRect(x: rect.minX * unit, y: rect.minY * unit, width: rect.width * unit, height: rect.height * unit)
            .offsetBy(dx: body.minX, dy: body.minY).insetBy(dx: 1, dy: 1)
        return Path(roundedRect: shape, cornerRadius: art.bodyRadius * unit)
    }

    /// Draws everything but the screen. The bezel covers the screen's corners.
    func draw(in context: inout GraphicsContext, bounds: CGRect) {
        let (body, screen) = layout(in: bounds)
        let unit = min(screen.width, screen.height)
        let radius = radius(unit: unit)

        // Draw it upright; a turned device lies with its top to the left.
        var upright = CGRect(origin: .zero, size: body.size)
        context.translateBy(x: body.minX, y: body.minY)
        if isTurned {
            upright.size = CGSize(width: body.height, height: body.width)
            context.translateBy(x: 0, y: body.height)
            context.rotate(by: .degrees(-90))
        }
        if let art {
            context.draw(Image(decorative: art.image, scale: 1).interpolation(.high), in: upright)
            return
        }
        let glass = upright.insetBy(dx: Self.band * unit, dy: Self.band * unit)
        let hole = upright.insetBy(dx: edge * unit, dy: (edge + chin) * unit)

        for button in buttons(on: upright, unit: unit) {
            context.fill(Path(roundedRect: button, cornerRadius: unit * 0.006), with: .color(Color(white: 0.24)))
        }
        func ring(_ outer: CGRect, _ outerRadius: Double) -> Path {
            var path = Path(roundedRect: outer, cornerRadius: outerRadius, style: .continuous)
            path.addRoundedRect(
                in: hole, cornerSize: CGSize(width: screenRadius * unit, height: screenRadius * unit), style: .continuous)
            return path
        }
        let metal = Gradient(colors: [Color(white: 0.46), Color(white: 0.22), Color(white: 0.34)])
        context.fill(
            ring(upright, radius),
            with: .linearGradient(metal, startPoint: .zero, endPoint: CGPoint(x: upright.maxX, y: upright.maxY)),
            style: FillStyle(eoFill: true))
        context.fill(
            ring(glass, radius - Self.band * unit), with: .color(Color(white: 0.03)), style: FillStyle(eoFill: true))

        if chin > 0 {
            let size = unit * 0.17
            let home = CGRect(
                x: hole.midX - size / 2, y: (hole.maxY + glass.maxY - size) / 2, width: size, height: size)
            context.stroke(Path(ellipseIn: home), with: .color(Color(white: 0.3)), lineWidth: unit * 0.008)
            let earpiece = CGRect(
                x: hole.midX - unit * 0.075, y: (glass.minY + hole.minY) / 2 - unit * 0.008,
                width: unit * 0.15, height: unit * 0.016)
            context.fill(Path(roundedRect: earpiece, cornerRadius: unit * 0.008), with: .color(Color(white: 0.2)))
        }

        // Over pixels the real screen does not have either.
        switch camera {
        case .none: break
        case .island:
            let island = CGRect(
                x: hole.midX - unit * 0.16, y: hole.minY + unit * 0.028, width: unit * 0.32, height: unit * 0.094)
            context.fill(Path(roundedRect: island, cornerRadius: island.height / 2), with: .color(.black))
        case .notch:
            // Starts in the bezel, so the two read as one piece.
            let notch = CGRect(
                x: hole.midX - unit * 0.2, y: hole.minY - unit * 0.01, width: unit * 0.4, height: unit * 0.087)
            let radius = unit * 0.05
            context.fill(
                Path(roundedRect: notch, cornerRadii: .init(bottomLeading: radius, bottomTrailing: radius)),
                with: .color(Color(white: 0.03)))
        case .punchHole:
            let size = unit * 0.056
            let lens = CGRect(x: hole.midX - size / 2, y: hole.minY + unit * 0.034, width: size, height: size)
            context.fill(Path(ellipseIn: lens), with: .color(.black))
        }
    }

    /// Shades a half open foldable along its hinge, so it reads as bent. Its picture is the open one.
    func drawBend(in context: inout GraphicsContext, bounds: CGRect) {
        let (body, _) = layout(in: bounds)
        context.clip(to: outline(in: bounds))
        // The hinge runs from the device's top to its bottom.
        let (start, end) = isTurned
            ? (CGPoint(x: body.midX, y: body.maxY), CGPoint(x: body.midX, y: body.minY))
            : (CGPoint(x: body.minX, y: body.midY), CGPoint(x: body.maxX, y: body.midY))
        let shade = Gradient(stops: [
            .init(color: .black.opacity(0), location: 0.3), .init(color: .black.opacity(0.32), location: 0.498),
            .init(color: .white.opacity(0.14), location: 0.502), .init(color: .white.opacity(0), location: 0.6),
        ])
        context.fill(Path(body), with: .linearGradient(shade, startPoint: start, endPoint: end))
    }

    private func buttons(on body: CGRect, unit: Double) -> [CGRect] {
        guard isPhone else { return [] }
        let depth = unit * 0.011
        func button(right: Bool, at top: Double, length: Double) -> CGRect {
            CGRect(
                x: right ? body.maxX - depth * 0.4 : body.minX - depth * 0.6,
                y: body.minY + body.height * top, width: depth, height: body.height * length)
        }
        return isIOS
            ? [
                button(right: false, at: 0.17, length: 0.035), button(right: false, at: 0.235, length: 0.065),
                button(right: false, at: 0.315, length: 0.065), button(right: true, at: 0.255, length: 0.105),
            ]
            : [button(right: true, at: 0.225, length: 0.055), button(right: true, at: 0.315, length: 0.12)]
    }
}
