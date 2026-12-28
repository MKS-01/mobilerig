// Draws the product pictures and tab icons, and writes src/assets/pictures.ts. Run from samples/rn-shop:
//   swiftc -O tools/art.swift -o /tmp/art && /tmp/art
// 1000 by 1000 on purpose: decoding them is part of the load.
import AppKit

typealias Draw = (CGContext, NSColor, NSColor) -> Void
let hues: [(String, NSColor)] = [
    ("blue", NSColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)), ("green", NSColor(srgbRed: 0.2, green: 0.72, blue: 0.35, alpha: 1)),
    ("orange", NSColor(srgbRed: 1, green: 0.58, blue: 0, alpha: 1)), ("red", NSColor(srgbRed: 0.93, green: 0.25, blue: 0.2, alpha: 1)),
    ("yellow", NSColor(srgbRed: 0.96, green: 0.78, blue: 0.05, alpha: 1)), ("graphite", NSColor(srgbRed: 0.36, green: 0.37, blue: 0.4, alpha: 1)),
]
let ink = NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 1), pale = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1)

func fill(_ c: CGContext, _ color: NSColor, _ path: CGPath) { c.addPath(path); c.setFillColor(color.cgColor); c.fillPath() }
func line(_ c: CGContext, _ color: NSColor, _ width: CGFloat, _ path: CGPath) {
    c.addPath(path); c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round); c.strokePath()
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}
func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil) }
func shape(_ build: (CGMutablePath) -> Void) -> CGPath { let p = CGMutablePath(); build(p); return p }
func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

// y grows downwards in all of these.
let kinds: [(String, Draw)] = [
    ("trainer", { c, main, dark in
        fill(c, main, shape { p in
            p.move(to: at(190, 400)); p.addCurve(to: at(400, 430), control1: at(250, 470), control2: at(340, 470))
            p.addCurve(to: at(640, 560), control1: at(470, 500), control2: at(540, 545)); p.addCurve(to: at(840, 680), control1: at(760, 580), control2: at(840, 610))
            p.addLine(to: at(170, 680)); p.addCurve(to: at(190, 400), control1: at(150, 580), control2: at(160, 480)); p.closeSubpath()
        })
        fill(c, dark, shape { p in
            p.move(to: at(190, 400)); p.addCurve(to: at(300, 452), control1: at(225, 440), control2: at(262, 452))
            p.addCurve(to: at(270, 680), control1: at(270, 520), control2: at(262, 600)); p.addLine(to: at(170, 680))
            p.addCurve(to: at(190, 400), control1: at(150, 580), control2: at(160, 480)); p.closeSubpath()
        })
        for i in 0..<4 { let x = 420 + CGFloat(i) * 58, y = 462 + CGFloat(i) * 32; line(c, pale, 14, shape { $0.move(to: at(x, y)); $0.addLine(to: at(x - 46, y + 62)) }) }
        fill(c, pale, box(150, 672, 710, 74, 37)); line(c, NSColor(white: 0.8, alpha: 1), 6, shape { $0.move(to: at(190, 712)); $0.addLine(to: at(820, 712)) })
    }),
    ("watch", { c, main, dark in
        fill(c, main, box(385, 130, 230, 250, 50)); fill(c, main, box(385, 620, 230, 250, 50))
        for y in [180, 240, 740, 800] as [CGFloat] { fill(c, dark, oval(486, y, 28, 28)) }
        fill(c, ink, box(300, 300, 400, 400, 110)); fill(c, NSColor(white: 0.05, alpha: 1), box(328, 328, 344, 344, 88)); fill(c, ink, box(698, 440, 26, 90, 13))
        line(c, dark, 26, shape { $0.addArc(center: at(500, 500), radius: 112, startAngle: 0, endAngle: .pi * 2, clockwise: false) })
        line(c, main, 26, shape { $0.addArc(center: at(500, 500), radius: 112, startAngle: -.pi / 2, endAngle: .pi * 0.85, clockwise: false) })
        line(c, pale, 14, shape { $0.move(to: at(500, 430)); $0.addLine(to: at(500, 500)); $0.addLine(to: at(545, 525)) })
    }),
    ("headphones", { c, main, dark in
        line(c, ink, 54, shape { $0.move(to: at(240, 600)); $0.addCurve(to: at(760, 600), control1: at(220, 130), control2: at(780, 130)) })
        line(c, main, 22, shape { $0.move(to: at(262, 480)); $0.addCurve(to: at(738, 480), control1: at(300, 180), control2: at(700, 180)) })
        fill(c, main, box(180, 520, 150, 270, 70)); fill(c, main, box(670, 520, 150, 270, 70))
        fill(c, dark, box(300, 545, 56, 220, 28)); fill(c, dark, box(644, 545, 56, 220, 28))
    }),
    ("lamp", { c, main, dark in
        fill(c, ink, box(330, 800, 340, 44, 22)); line(c, ink, 26, shape { $0.move(to: at(500, 810)); $0.addLine(to: at(360, 560)); $0.addLine(to: at(560, 320)) })
        fill(c, dark, oval(334, 534, 52, 52))
        fill(c, NSColor(srgbRed: 1, green: 0.93, blue: 0.66, alpha: 0.55), shape { $0.move(to: at(548, 420)); $0.addLine(to: at(470, 800)); $0.addLine(to: at(930, 740)); $0.addLine(to: at(745, 330)); $0.closeSubpath() })
        fill(c, main, shape { $0.move(to: at(530, 260)); $0.addCurve(to: at(640, 215), control1: at(550, 215), control2: at(600, 195)); $0.addLine(to: at(770, 320)); $0.addLine(to: at(530, 440)); $0.closeSubpath() })
    }),
    ("mug", { c, main, dark in
        line(c, main, 52, shape { $0.addArc(center: at(690, 540), radius: 108, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false) })
        fill(c, main, shape { p in p.move(to: at(260, 330)); p.addLine(to: at(700, 330)); p.addLine(to: at(700, 700)); p.addQuadCurve(to: at(600, 800), control: at(700, 800)); p.addLine(to: at(360, 800)); p.addQuadCurve(to: at(260, 700), control: at(260, 800)); p.closeSubpath() })
        fill(c, dark, oval(260, 285, 440, 92)); fill(c, NSColor(srgbRed: 0.3, green: 0.18, blue: 0.1, alpha: 1), oval(292, 304, 376, 62))
        fill(c, pale, box(300, 520, 360, 40)); fill(c, pale, box(300, 590, 360, 18))
        for x in [390, 480, 570] as [CGFloat] { line(c, NSColor(white: 0.62, alpha: 0.6), 16, shape { $0.move(to: at(x, 250)); $0.addCurve(to: at(x, 130), control1: at(x - 44, 210), control2: at(x + 44, 170)) }) }
    }),
    ("chair", { c, main, dark in
        for (x, to) in [(350, 290), (650, 710)] as [(CGFloat, CGFloat)] { line(c, ink, 26, shape { $0.move(to: at(x, 620)); $0.addLine(to: at(to, 870)) }) }
        for (x, to) in [(420, 400), (580, 600)] as [(CGFloat, CGFloat)] { line(c, NSColor(white: 0.3, alpha: 1), 20, shape { $0.move(to: at(x, 620)); $0.addLine(to: at(to, 820)) }) }
        fill(c, main, box(300, 150, 400, 400, 120)); fill(c, dark, box(270, 540, 460, 110, 55)); fill(c, main, box(270, 520, 460, 84, 42))
        for y in [270, 350, 430] as [CGFloat] { fill(c, dark, box(380, y, 240, 22, 11)) }
    }),
    ("backpack", { c, main, dark in
        line(c, ink, 30, shape { $0.move(to: at(420, 210)); $0.addCurve(to: at(580, 210), control1: at(420, 110), control2: at(580, 110)) })
        fill(c, dark, box(215, 470, 120, 300, 50)); fill(c, dark, box(665, 470, 120, 300, 50)); fill(c, main, box(270, 180, 460, 660, 150))
        fill(c, dark, box(320, 520, 360, 260, 60)); fill(c, main, box(336, 580, 328, 184, 44)); line(c, pale, 12, shape { $0.move(to: at(350, 560)); $0.addLine(to: at(650, 560)) })
        line(c, dark, 12, shape { $0.move(to: at(330, 380)); $0.addCurve(to: at(670, 380), control1: at(400, 420), control2: at(600, 420)) }); fill(c, pale, box(480, 556, 34, 66, 12))
    }),
    ("bottle", { c, main, dark in
        fill(c, ink, box(420, 120, 160, 120, 30)); fill(c, dark, box(400, 226, 200, 50, 16)); fill(c, main, box(350, 270, 300, 600, 90))
        fill(c, NSColor(white: 1, alpha: 0.22), box(385, 320, 46, 490, 23)); fill(c, pale, box(350, 520, 300, 130)); fill(c, dark, box(470, 560, 60, 50, 12))
    }),
]

func picture(_ size: Int, _ draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.translateBy(x: 0, y: CGFloat(size)); c.scaleBy(x: 1, y: -1); draw(c)
    return rep
}

var table = "// Written by tools/art.swift.\nexport const kinds = [\(kinds.map { "'\($0.0)'" }.joined(separator: ", "))] as const;\nexport const hues = [\(hues.map { "'\($0.0)'" }.joined(separator: ", "))] as const;\n\n/** pictures[kind][hue] */\nexport const pictures: number[][] = [\n"
for (kind, draw) in kinds {
    table += "  [\n"
    for (hue, color) in hues {
        let rep = picture(1000) { c in
            let light = color.blended(withFraction: 0.86, of: .white)!, deep = color.blended(withFraction: 0.68, of: .white)!
            let gradient = CGGradient(colorsSpace: nil, colors: [light.cgColor, deep.cgColor] as CFArray, locations: nil)!
            c.drawLinearGradient(gradient, start: .zero, end: at(1000, 1000), options: [])
            fill(c, NSColor(white: 0, alpha: 0.08), oval(200, 830, 600, 70))
            draw(c, color, color.blended(withFraction: 0.32, of: .black)!)
        }
        try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])!.write(to: URL(filePath: "src/assets/products/\(kind)-\(hue).jpg"))
        table += "    require('./products/\(kind)-\(hue).jpg'),\n"
    }
    table += "  ],\n"
}
table += "];\n"
try! table.write(toFile: "src/assets/pictures.ts", atomically: true, encoding: .utf8)

// Tab icons: outlines at three sizes, tinted by the app.
let icons: [(String, (CGContext) -> Void)] = [
    ("shop", { c in line(c, .black, 7, box(16, 34, 64, 50, 9)); line(c, .black, 7, shape { $0.move(to: at(34, 46)); $0.addLine(to: at(34, 28)); $0.addCurve(to: at(62, 28), control1: at(34, 8), control2: at(62, 8)); $0.addLine(to: at(62, 46)) }) }),
    ("cart", { c in line(c, .black, 7, shape { $0.move(to: at(8, 16)); $0.addLine(to: at(22, 16)); $0.addLine(to: at(33, 62)); $0.addLine(to: at(76, 62)); $0.addLine(to: at(86, 28)); $0.addLine(to: at(25, 28)) }); fill(c, .black, oval(32, 73, 13, 13)); fill(c, .black, oval(64, 73, 13, 13)) }),
    ("load", { c in line(c, .black, 7, shape { $0.addArc(center: at(48, 56), radius: 36, startAngle: .pi * 0.88, endAngle: .pi * 0.12, clockwise: false) }); line(c, .black, 7, shape { $0.move(to: at(48, 56)); $0.addLine(to: at(64, 38)) }); fill(c, .black, oval(42, 50, 12, 12)) }),
    ("search", { c in line(c, .black, 9, oval(16, 16, 48, 48)); line(c, .black, 9, shape { $0.move(to: at(59, 59)); $0.addLine(to: at(80, 80)) }) }),
]
for (name, draw) in icons {
    for scale in 1...3 {
        let rep = picture(24 * scale) { c in c.scaleBy(x: CGFloat(scale) / 4, y: CGFloat(scale) / 4); draw(c) }
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "src/assets/icons/\(name)\(scale == 1 ? "" : "@\(scale)x").png"))
    }
}
let sheet = picture(1200) { c in }
let g = NSGraphicsContext(bitmapImageRep: sheet)!; NSGraphicsContext.current = g
for (i, k) in kinds.enumerated() { for j in 0..<6 { NSImage(contentsOfFile: "src/assets/products/\(k.0)-\(hues[j].0).jpg")!.draw(in: NSRect(x: j * 150, y: 1050 - i * 150, width: 148, height: 148)) } }
for (i, n) in icons.enumerated() { NSColor.white.setFill(); NSRect(x: 960, y: 1000 - i * 160, width: 150, height: 150).fill(); NSImage(contentsOfFile: "src/assets/icons/\(n.0)@3x.png")!.draw(in: NSRect(x: 975, y: 1015 - i * 160, width: 120, height: 120)) }
if CommandLine.arguments.count > 1 { try! sheet.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1])) }
