// The strongest colours in a picture, in sRGB, with Apple's own values above them to compare with.
// swift colours.swift shot.png [x y width height, as fractions of the picture from its top left]
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first, let picture = NSBitmapImageRep(data: (try? Data(contentsOf: URL(filePath: path))) ?? Data())?.cgImage
else { fatalError("usage: swift colours.swift shot.png [x y width height]") }
let part = args.count == 5 ? args[1...].compactMap(Double.init) : [0, 0, 1, 1]

for name in [NSAppearance.Name.darkAqua, .aqua] {
    NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
        let named: [(String, NSColor)] = [
            ("blue", .systemBlue), ("green", .systemGreen), ("orange", .systemOrange), ("yellow", .systemYellow), ("red", .systemRed),
        ]
        let values = named.map { name, colour in
            let c = colour.usingColorSpace(.sRGB)!
            let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { String(format: "%02x", Int(($0 * 255).rounded())) }
            return "\(name) #\(parts.joined())"
        }
        print(name == .aqua ? "light:" : "dark: ", values.joined(separator: "  "))
    }
}

// A screenshot is in the display's own colour space, so its raw bytes are not the values above.
let width = picture.width, height = picture.height
var bytes = [UInt8](repeating: 0, count: width * height * 4)
let context = CGContext(
    data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))

func span(_ start: Double, _ length: Double, _ whole: Int) -> Range<Int> {
    let from = min(max(Int(start * Double(whole)), 0), whole)
    return from..<min(max(Int((start + length) * Double(whole)), from), whole)
}
var counts: [Int: Int] = [:]
for y in span(part[1], part[3], height) {
    for x in span(part[0], part[2], width) {
        let i = (y * width + x) * 4
        let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        if max(r, g, b) - min(r, g, b) > 110 { counts[r << 16 | g << 8 | b, default: 0] += 1 }
    }
}
for (colour, count) in counts.sorted(by: { $0.value > $1.value }).prefix(8) { print(String(format: "#%06x  %d px", colour, count)) }
