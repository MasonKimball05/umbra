// Draws the icons: the moon is the prompt, and the dash beside it is the cursor. All on one sheet, or one on its own.
// Usage: swift scripts/icons.swift sheet <output.png>   |   swift scripts/icons.swift <id> <output.png> <size>
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: Double = 1) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha) }
func gradient(_ stops: [(Double, CGColor)]) -> CGGradient { CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })! }
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func glow(_ g: CGContext, _ stops: [(Double, CGColor)], _ x: Double, _ y: Double, _ r: Double) { g.drawRadialGradient(gradient(stops), startCenter: point(x, y), startRadius: 0, endCenter: point(x, y), endRadius: r, options: []) }
func disc(_ x: Double, _ y: Double, _ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil) }
func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
func stroke(_ points: [CGPoint], _ width: Double) -> CGPath {
    let line = CGMutablePath(); line.addLines(between: points)
    return line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
}
func fill(_ g: CGContext, _ path: CGPath, _ c: CGColor) { g.addPath(path); g.setFillColor(c); g.fillPath() }
func shade(_ g: CGContext, _ path: CGPath, _ stops: [(Double, CGColor)], _ a: CGPoint, _ b: CGPoint) {
    g.saveGState(); g.addPath(path); g.clip(); g.drawLinearGradient(gradient(stops), start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); g.restoreGState()
}

let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
let white = color(0xffffff), corner = (point(200, 924), point(824, 100))
func ground(_ g: CGContext, _ a: Int, _ b: Int) { shade(g, tile, [(0, color(a)), (1, color(b))], corner.0, corner.1) }

/// The prompt: > and _
func prompt(_ x: Double, _ y: Double, _ s: Double, _ width: Double) -> CGPath {
    let whole = CGMutablePath()
    whole.addPath(stroke([point(x - 190 * s, y + 165 * s), point(x - 15 * s, y), point(x - 190 * s, y - 165 * s)], width * s))
    whole.addPath(stroke([point(x + 60 * s, y - 165 * s), point(x + 215 * s, y - 165 * s)], width * s))
    return whole
}
func crescent(_ x: Double, _ y: Double, _ r: Double, _ dx: Double, _ dy: Double, _ inner: Double) -> CGPath { disc(x, y, r).subtracting(disc(x + dx, y + dy, inner)) }

let ideas: [(id: String, name: String, draw: (CGContext) -> Void)] = [
    ("night", "Night", { g in
        ground(g, 0x2c3a68, 0x10142c)
        fill(g, crescent(400, 520, 232, -108, 0, 212), white)
        fill(g, bar(676, 306, 172, 62, 31), color(0xffc37a))
    }),
    ("slim", "Slim", { g in
        ground(g, 0x2c3a68, 0x10142c)
        fill(g, crescent(398, 530, 240, -62, 0, 226), white)
        fill(g, bar(560, 282, 270, 56, 28), color(0xffc37a))
    }),
    ("earthshine", "Earthshine", { g in
        ground(g, 0x26345f, 0x0d1126)
        // The dark part of the moon still shows.
        fill(g, disc(424, 526, 236), color(0x6f82c4, 0.34))
        fill(g, crescent(424, 526, 236, -92, 0, 226), white)
        fill(g, bar(712, 290, 150, 60, 30), color(0xffc37a))
    }),
    ("block", "Block Cursor", { g in
        ground(g, 0x2c3a68, 0x10142c)
        fill(g, crescent(392, 512, 244, -108, 0, 222), white)
        fill(g, bar(708, 372, 124, 280, 30), color(0xffc37a))
    }),
    ("blood", "Blood Moon", { g in
        ground(g, 0x4a1d2a, 0x170a12)
        shade(g, crescent(400, 520, 232, -108, 0, 212), [(0, color(0xffc08a)), (1, color(0xe8532f))], point(520, 750), point(560, 290))
        fill(g, bar(676, 306, 172, 62, 31), color(0xfff1e4))
    }),
    ("glow", "Glow", { g in
        ground(g, 0x17161f, 0x050508)
        let moon = crescent(400, 520, 232, -70, 0, 218)
        g.saveGState(); g.addPath(tile); g.clip(); g.beginTransparencyLayer(auxiliaryInfo: nil)
        glow(g, [(0, color(0xffffff, 0.62)), (0.62, color(0xffffff, 0.42)), (1, color(0xffffff, 0))], 440, 520, 372)
        g.endTransparencyLayer(); g.restoreGState()
        fill(g, disc(392, 520, 228), color(0x050508)); fill(g, moon, white)
        fill(g, bar(700, 300, 156, 60, 30), white)
    }),
    ("dawn", "Dawn", { g in
        ground(g, 0x8f7bf2, 0xf08a6a)
        fill(g, crescent(400, 520, 232, -108, 0, 212), white)
        fill(g, bar(676, 306, 172, 62, 31), white)
    }),
    ("daylight", "Daylight", { g in
        ground(g, 0xffffff, 0xd9e0f2)
        fill(g, crescent(400, 520, 232, -108, 0, 212), color(0x1f2a58))
        fill(g, bar(676, 306, 172, 62, 31), color(0xf08a4b))
    }),
    ("teal", "Teal", { g in
        ground(g, 0x1f7f80, 0x0d2b40)
        fill(g, crescent(400, 520, 232, -108, 0, 212), white)
        fill(g, bar(676, 306, 172, 62, 31), color(0xffa873))
    }),
]

/// Earthshine with a band across it, for the copy that's for trying things out.
func dev(_ g: CGContext, _ size: Double) {
    g.scaleBy(x: size / 1024, y: size / 1024)
    g.addPath(tile); g.clip(); ideas.first { $0.id == "earthshine" }!.draw(g)
    g.setFillColor(color(0xffc37a)); g.fill(CGRect(x: 100, y: 100, width: 824, height: 176))
    let words = NSAttributedString(string: "DEV", attributes: [.font: NSFont.systemFont(ofSize: 150, weight: .heavy), .kern: 14, .foregroundColor: NSColor(cgColor: color(0x10142c))!])
    words.draw(at: NSPoint(x: 512 - words.size().width / 2, y: 188 - words.size().height / 2))
}

func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    draw(context.cgContext)
    return rep.representation(using: .png, properties: [:])!
}
func draw(_ index: Int, _ g: CGContext, _ x: Double, _ y: Double, _ size: Double) {
    g.saveGState(); g.translateBy(x: x, y: y); g.scaleBy(x: size / 1024, y: size / 1024)
    g.addPath(tile); g.clip(); ideas[index].draw(g); g.restoreGState()
}

let words = CommandLine.arguments
if words[1] == "sheet" {
    let data = canvas(940, 1040) { g in
        g.setFillColor(color(0xe9e9ee)); g.fill(CGRect(x: 0, y: 0, width: 940, height: 1040))
        for index in ideas.indices {
            let x = Double(index % 3) * 305 + 20, y = 1040 - Double(index / 3 + 1) * 340
            draw(index, g, x, y + 60, 250)
            // As small as in the Dock and in a list.
            draw(index, g, x + 238, y + 190, 52); draw(index, g, x + 246, y + 140, 30)
            let title = NSMutableAttributedString(string: ideas[index].id + "  ", attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: NSColor.black])
            title.append(NSAttributedString(string: ideas[index].name, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.darkGray]))
            title.draw(at: NSPoint(x: x + 26, y: y + 40))
        }
    }
    try! data.write(to: URL(fileURLWithPath: words[2]))
} else if words[1] == "dev" {
    let size = Int(words[3])!
    try! canvas(size, size) { dev($0, Double(size)) }.write(to: URL(fileURLWithPath: words[2]))
} else {
    let size = Int(words[3])!, index = ideas.firstIndex { $0.id == words[1] }!
    try! canvas(size, size) { draw(index, $0, 0, 0, Double(size)) }.write(to: URL(fileURLWithPath: words[2]))
}
