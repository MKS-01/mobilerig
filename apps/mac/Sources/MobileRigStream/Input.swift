import CoreGraphics

/// Where the picture sits in the view, and where on the device a click in the view lands.
public enum ScreenGeometry {
    /// The picture at its own shape, as large as fits, centred: what the layer draws.
    public static func pictureRect(picture: CGSize, in bounds: CGRect) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return .zero }
        let scale = min(bounds.width / picture.width, bounds.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// A point as fractions of the picture, from its top left. The point must come from a
    /// flipped view. A drag that leaves the picture stays on its edge.
    public static func fraction(of point: CGPoint, picture: CGSize, in bounds: CGRect) -> CGPoint? {
        let rect = pictureRect(picture: picture, in: bounds)
        guard rect.width > 0, rect.height > 0 else { return nil }
        return CGPoint(
            x: min(1, max(0, (point.x - rect.minX) / rect.width)),
            y: min(1, max(0, (point.y - rect.minY) / rect.height))
        )
    }
}

/// Key presses by the web names the rig takes (`KeyboardEvent.key`).
public enum DeviceKey {
    // By key code: the same place on every keyboard layout.
    private static let named: [UInt16: String] = [
        36: "Enter", 76: "Enter", 48: "Tab", 51: "Backspace", 53: "Escape", 117: "Delete",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
        123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
    ]

    /// Nil for a key the rig would refuse: it takes printable ASCII, one character at a time.
    public static func name(keyCode: UInt16, characters: String?) -> String? {
        if let name = named[keyCode] { return name }
        guard let characters, characters.unicodeScalars.count == 1,
            let scalar = characters.unicodeScalars.first, (0x20...0x7e).contains(scalar.value)
        else { return nil }
        return characters
    }
}
