import AppKit

/// The real device's body: Apple's bezels from Xcode, or Google's frames from the Android SDK.
/// Read from this Mac when they are here, and never copied into the app: they are not ours to ship.
final class DeviceArt {
    /// The upright body with a hole for the screen, camera and buttons included.
    let image: CGImage
    /// In the art's own units, from the top left, as are the rectangles.
    let size: CGSize
    let screen: CGRect
    /// The body without its buttons, for its shadow and for dragging.
    let body: CGRect
    let bodyRadius: Double
    /// The screen's corners: top left, top right, bottom right, bottom left.
    let corners: [Double]
    /// What the screen shows at full size.
    let pixels: CGSize

    private init(
        image: CGImage, size: CGSize, screen: CGRect, body: CGRect, bodyRadius: Double, corners: [Double], pixels: CGSize
    ) {
        (self.image, self.size, self.screen, self.body) = (image, size, screen, body)
        (self.bodyRadius, self.corners, self.pixels) = (bodyRadius, corners, pixels)
    }

    // MARK: Finding it

    private struct Display {
        let pixels: CGSize
        let load: () -> DeviceArt?
    }

    private static var displays: [String: [Display]] = [:]
    private static var loaded: [String: DeviceArt?] = [:]
    /// Who has device windows open.
    private static var users: Set<ObjectIdentifier> = []

    static func keep(for user: RigModel) { users.insert(ObjectIdentifier(user)) }

    /// Each picture is some 11 MB, so with the last device window they go too.
    static func letGo(of user: RigModel) {
        users.remove(ObjectIdentifier(user))
        if users.isEmpty { (displays, loaded) = ([:], [:]) }
    }

    /// The art for the screen now shown: a foldable has one for each. Nil when this Mac has none.
    static func find(name: String, isIOS: Bool, picture: CGSize) -> DeviceArt? {
        // The name comes from the rig and goes into a path.
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9 ().\-]{0,63}/) != nil else { return nil }
        if displays[name] == nil { displays[name] = isIOS ? appleDisplays(name) : googleDisplays(name) }
        let shape = { (size: CGSize) in min(size.width, size.height) / max(size.width, size.height) }
        let all = displays[name, default: []].enumerated()
        let fit = picture == .zero
            ? all.first { _ in true }
            : all.min { abs(shape($0.element.pixels) - shape(picture)) < abs(shape($1.element.pixels) - shape(picture)) }
        guard let fit, picture == .zero || abs(shape(fit.element.pixels) - shape(picture)) < 0.02 else { return nil }
        let key = "\(name) \(fit.offset)"
        if let known = loaded[key] { return known }
        let art = fit.element.load()
        loaded[key] = art
        return art
    }

    /// Enough for the tallest window on a Retina screen.
    private static let renderedHeight = 2400.0

    private static func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        let scale = renderedHeight / max(size.width, size.height)
        guard let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        // From the top left, like everything else here.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }

    /// Where a drawing is more solid than clear.
    private static func visibleBounds(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGRect? {
        let (width, height) = (Int(size.width), Int(size.height))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        guard let alpha = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // Through the middle both ways: every body is widest and tallest there.
        let across = (0..<width).filter { alpha[height / 2 * width + $0] > 127 }
        let along = (0..<height).filter { alpha[$0 * width + width / 2] > 127 }
        guard let left = across.first, let right = across.last, let top = along.first, let bottom = along.last else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    // MARK: Apple's, from Xcode

    private struct Capabilities: Decodable {
        struct Screen: Decodable {
            let width, height, scale: Double
            let chromeIdentifier, framebufferMaskIdentifier: String?
            let cornerRadiusUL, cornerRadiusUR, cornerRadiusLR, cornerRadiusLL: Double?
        }
        struct All: Decodable { let displays: [Screen] }
        let capabilities: All
    }

    private struct Profile: Decodable { let sensorBarImage: String? }

    private struct Chrome: Decodable {
        struct Images: Decodable {
            struct Sizing: Decodable { let leftWidth, rightWidth, topHeight, bottomHeight: Double }
            let topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left: String
            let composite: String?
            let sizing: Sizing
        }
        struct Paths: Decodable {
            struct Border: Decodable { let cornerRadiusX: Double }
            let simpleOutsideBorder: Border
        }
        struct Button: Decodable {
            struct Offsets: Decodable { let normal: CGPointJSON }
            let image, anchor, align: String
            let onTop: Bool
            let offsets: Offsets
        }
        struct CGPointJSON: Decodable { let x, y: Double }
        let images: Images
        let paths: Paths
        let inputs: [Button]
    }

    private static func appleDisplays(_ name: String) -> [Display] {
        let device = URL(filePath: "/Library/Developer/CoreSimulator/Profiles/DeviceTypes")
            .appending(path: "\(name).simdevicetype/Contents/Resources")
        func plist<T: Decodable>(_ file: String, as: T.Type) -> T? {
            (try? Data(contentsOf: device.appending(path: file)))
                .flatMap { try? PropertyListDecoder().decode(T.self, from: $0) }
        }
        let sensor = plist("profile.plist", as: Profile.self)?.sensorBarImage
            .flatMap { PDF(device.appending(path: "\($0).pdf")) }
        return (plist("capabilities.plist", as: Capabilities.self)?.capabilities.displays ?? []).compactMap { screen in
            guard let id = screen.chromeIdentifier?.split(separator: ".").last else { return nil }
            let mask = screen.framebufferMaskIdentifier.flatMap { PDF(device.appending(path: "\($0).pdf")) }
            return Display(pixels: CGSize(width: screen.width, height: screen.height)) {
                apple(screen, chrome: String(id), mask: mask, sensor: sensor)
            }
        }
    }

    private static func apple(_ display: Capabilities.Screen, chrome: String, mask: PDF?, sensor: PDF?) -> DeviceArt? {
        let folder = URL(filePath: "/Library/Developer/DeviceKit/Chrome/\(chrome).devicechrome/Contents/Resources")
        guard let json = try? Data(contentsOf: folder.appending(path: "chrome.json")),
            let chrome = try? JSONDecoder().decode(Chrome.self, from: json)
        else { return nil }
        func pdf(_ name: String) -> PDF? { PDF(folder.appending(path: "\(name).pdf")) }

        let (points, edge) = (CGSize(width: display.width / display.scale, height: display.height / display.scale), chrome.images.sizing)
        /// How far the buttons stand out.
        let out = 3.0
        let whole = CGRect(
            x: out, y: out, width: points.width + edge.leftWidth + edge.rightWidth,
            height: points.height + edge.topHeight + edge.bottomHeight)
        let screen = CGRect(origin: CGPoint(x: whole.minX + edge.leftWidth, y: whole.minY + edge.topHeight), size: points)
        let size = CGSize(width: whole.width + 2 * out, height: whole.height + 2 * out)
        guard let bezel = bezel(chrome.images, body: whole, pdf: pdf),
            // Some of Apple's drawings have clear space around them.
            let body = visibleBounds(size, bezel)
        else { return nil }

        let buttons = chrome.inputs.compactMap { button -> (PDF, CGRect, Bool)? in
            guard let art = pdf(button.image) else { return nil }
            let at = button.offsets.normal
            var frame = CGRect(origin: .zero, size: art.size)
            switch button.align {
            case "center": frame.origin.x = body.midX + at.x - frame.width / 2
            case "trailing": frame.origin.x = body.maxX + at.x - frame.width
            default: frame.origin.x = body.minX + at.x
            }
            frame.origin.y = body.minY + at.y
            switch button.anchor {
            case "left": frame.origin.x = body.minX - out
            case "right": frame.origin.x = body.maxX + out - frame.width
            case "top": frame.origin.y = body.minY - out
            default: frame.origin.y = body.maxY + at.y
            }
            return (art, frame, button.onTop)
        }

        let image = render(size) { context in
            for (art, frame, onTop) in buttons where !onTop { art.draw(in: frame, context) }
            bezel(context)
            context.saveGState()
            context.setBlendMode(.destinationOut)
            if let mask { mask.draw(in: screen, context) } else { context.fill(screen) }
            context.restoreGState()
            for (art, frame, onTop) in buttons where onTop { art.draw(in: frame, context) }
            // The notch. A Dynamic Island is drawn by iOS itself, and Apple's image of it is empty.
            if let sensor {
                sensor.draw(
                    in: CGRect(
                        x: screen.midX - sensor.size.width / 2, y: screen.minY, width: sensor.size.width,
                        height: sensor.size.height), context)
            }
        }
        guard let image else { return nil }
        return DeviceArt(
            image: image, size: size, screen: screen, body: body, bodyRadius: chrome.paths.simpleOutsideBorder.cornerRadiusX,
            corners: [display.cornerRadiusUL, display.cornerRadiusUR, display.cornerRadiusLR, display.cornerRadiusLL].map { $0 ?? 0 },
            pixels: CGSize(width: display.width, height: display.height))
    }

    /// One drawing of the whole bezel when it is made for this screen, else its corners and stretched edges,
    /// else that drawing scaled, if it has the same shape: the open iPhone Duo's has no real corners.
    private static func bezel(_ images: Chrome.Images, body: CGRect, pdf: (String) -> PDF?) -> ((CGContext) -> Void)? {
        if let whole = images.composite.flatMap(pdf), abs(whole.size.width - body.width) < 5, abs(whole.size.height - body.height) < 5 {
            return { whole.draw(in: body, $0) }
        }
        guard let tl = pdf(images.topLeft), let tr = pdf(images.topRight), let bl = pdf(images.bottomLeft),
            let br = pdf(images.bottomRight), let top = pdf(images.top), let bottom = pdf(images.bottom),
            let left = pdf(images.left), let right = pdf(images.right),
            // Apple's stand-in for a bezel it has not drawn is one picture in every place.
            tl.size != top.size,
            tl.size.width + tr.size.width < body.width, tl.size.height + bl.size.height < body.height
        else {
            guard let whole = images.composite.flatMap(pdf),
                abs(whole.size.width / whole.size.height - body.width / body.height) < 0.005
            else { return nil }
            return { whole.draw(in: body, $0) }
        }
        return { context in
            func put(_ art: PDF, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
                art.draw(in: CGRect(x: x, y: y, width: width, height: height), context)
            }
            context.setFillColor(.black)
            context.fill(body.insetBy(dx: tl.size.width - 1, dy: tl.size.height - 1))
            // The edges run a little under the corners, so no seam shows between them.
            let (across, along) = (body.width - tl.size.width - tr.size.width + 1, body.height - tl.size.height - bl.size.height + 1)
            put(top, body.minX + tl.size.width - 0.5, body.minY, across, top.size.height)
            put(bottom, body.minX + bl.size.width - 0.5, body.maxY - bottom.size.height, across, bottom.size.height)
            put(left, body.minX, body.minY + tl.size.height - 0.5, left.size.width, along)
            put(right, body.maxX - right.size.width, body.minY + tr.size.height - 0.5, right.size.width, along)
            put(tl, body.minX, body.minY, tl.size.width, tl.size.height)
            put(tr, body.maxX - tr.size.width, body.minY, tr.size.width, tr.size.height)
            put(bl, body.minX, body.maxY - bl.size.height, bl.size.width, bl.size.height)
            put(br, body.maxX - br.size.width, body.maxY - br.size.height, br.size.width, br.size.height)
        }
    }

    private nonisolated struct PDF {
        private let page: CGPDFPage
        var size: CGSize { page.getBoxRect(.cropBox).size }

        init?(_ file: URL) {
            guard let page = CGPDFDocument(file as CFURL)?.page(at: 1) else { return nil }
            self.page = page
        }

        func draw(in rect: CGRect, _ context: CGContext) {
            let box = page.getBoxRect(.cropBox)
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: rect.width / box.width, y: -rect.height / box.height)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.clip(to: box)
            context.drawPDFPage(page)
            context.restoreGState()
        }
    }

    // MARK: Google's, from the Android SDK

    private static func googleDisplays(_ name: String) -> [Display] {
        let skin = name.lowercased().replacing(" ", with: "_")
        let homes = [
            URL.homeDirectory.appending(path: "Library/Android/sdk"),
            URL(filePath: "/opt/homebrew/share/android-commandlinetools"),
        ]
        for home in homes {
            let folder = home.appending(path: "skins/\(skin)")
            // A foldable has one folder for each way it is held.
            let found = [folder, folder.appending(path: "default"), folder.appending(path: "closed")].compactMap(google)
            if !found.isEmpty { return found }
        }
        return []
    }

    private static func google(_ folder: URL) -> Display? {
        guard let layout = try? String(contentsOf: folder.appending(path: "layout"), encoding: .utf8),
            let display = layout.firstMatch(of: /display\s*\{\s*width\s+(\d+)\s+height\s+(\d+)/),
            let whole = layout.firstMatch(of: /layouts\s*\{\s*\w+\s*\{\s*width\s+(\d+)\s+height\s+(\d+)/),
            let at = layout.firstMatch(of: /name\s+device\s+x\s+(\d+)\s+y\s+(\d+)/),
            let back = layout.firstMatch(of: /background\s*\{\s*image\s+([\w\-]+\.\w+)/),
            let width = Double(display.1), let height = Double(display.2), let x = Double(at.1), let y = Double(at.2),
            let allWidth = Double(whole.1), let allHeight = Double(whole.2)
        else { return nil }
        let mask = layout.firstMatch(of: /mask\s+([\w\-]+\.\w+)/)?.1
        func image(_ file: Substring) -> CGImage? {
            CGImageSourceCreateWithURL(folder.appending(path: String(file)) as CFURL, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        return Display(pixels: CGSize(width: width, height: height)) {
            guard let frame = image(back.1) else { return nil }
            let size = CGSize(width: allWidth, height: allHeight)
            let screen = CGRect(x: x, y: y, width: width, height: height)
            let short = min(width, height)
            let art = render(size) { context in
                func put(_ image: CGImage, in rect: CGRect) {
                    context.saveGState()
                    context.translateBy(x: rect.minX, y: rect.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
                    context.restoreGState()
                }
                put(frame, in: CGRect(origin: .zero, size: size))
                if let mask = mask.flatMap(image) { put(mask, in: screen) }
            }
            guard let art else { return nil }
            // The frame does not say how round it is. Rounder than it is stays hidden behind it.
            let radius = (max(width, height) / short > 1.7 ? 0.08 : 0.055) * short
            return DeviceArt(
                image: art, size: size, screen: screen,
                body: CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.01, dy: size.height * 0.004),
                bodyRadius: radius + 2 * min(x, y), corners: Array(repeating: radius, count: 4), pixels: screen.size)
        }
    }
}

extension DeviceArt: Equatable {
    /// Loaded once each, so the same art is the same object.
    static func == (a: DeviceArt, b: DeviceArt) -> Bool { a === b }
}
