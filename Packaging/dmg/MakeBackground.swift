// Draws the disk image window's background: a quiet night sky like the app icon's, deep navy
// fading to indigo with a scattering of stars; an arrow from the app to Applications; light pills
// under the icons' names; and a hint for the first launch. Run from the repository by
// Packaging/make-dmg.sh, which passes the output folder; writes background.png and background@2x.png.
import AppKit

// Taller than the window's content, so no edge shows whatever the title bar's height. Positions
// are from the top left, like Finder's: the icons sit at (165, 175) and (435, 175).
let size = NSSize(width: 600, height: 380)
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The same random numbers on every run, so the sky doesn't change between builds.
struct Random {
    var state: UInt64
    mutating func next() -> CGFloat {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
    }
    mutating func between(_ low: CGFloat, _ high: CGFloat) -> CGFloat { low + (high - low) * next() }
}

/// A soft round wash of colour, fading to nothing at its edge.
func blob(_ ctx: CGContext, center: CGPoint, radius: CGFloat, _ tint: NSColor) {
    let colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                           options: [])
}

/// Film grain, one random grey per pixel.
func grain(_ ctx: CGContext, scale: CGFloat, alpha: CGFloat) {
    let width = Int(size.width * scale), height = Int(size.height * scale)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    var seed: UInt32 = 0x9E3779B9
    let a = UInt32(alpha * 255)
    for i in stride(from: 0, to: bytes.count, by: 4) {
        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
        let v = UInt32(seed & 0xFF) * a / 255
        bytes[i] = UInt8(v); bytes[i + 1] = UInt8(v); bytes[i + 2] = UInt8(v); bytes[i + 3] = UInt8(a)
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    ctx.saveGState()
    ctx.setBlendMode(.overlay)
    ctx.draw(image, in: CGRect(origin: .zero, size: size))
    ctx.restoreGState()
}

/// Where Finder writes the icons' names. Kept free of stars so the names stay easy to read.
let labels = [CGRect(x: 95, y: 230, width: 140, height: 30), CGRect(x: 365, y: 230, width: 140, height: 30)]

/// Stars: a light scattering, fainter towards the bottom where the sky is lighter.
func stars(_ ctx: CGContext) {
    var random = Random(state: 0x5EED_2026_1113)
    for _ in 0..<160 {
        let point = CGPoint(x: random.between(0, size.width), y: random.between(0, size.height))
        let radius = 0.3 + 0.7 * pow(random.next(), 2), alpha = random.between(0.2, 0.8) * (1 - 0.6 * point.y / size.height)
        guard !labels.contains(where: { $0.contains(point) }) else { continue }
        ctx.setFillColor(NSColor(white: 1, alpha: alpha).cgColor)
        ctx.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// A rounded pill of light paper, for text to sit on.
func paper(_ rect: CGRect) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -2)
    shadow.shadowBlurRadius = 8
    shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
    shadow.set()
    color(0xFBF8F2, 0.92).setFill()
    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    NSGraphicsContext.restoreGraphicsState()
}

/// The arrow: a gentle arc from the app to Applications.
func arrow(_ ctx: CGContext) {
    let start = CGPoint(x: 250, y: 180), tip = CGPoint(x: 350, y: 180)
    let path = CGMutablePath()
    path.move(to: start)
    path.addQuadCurve(to: tip, control: CGPoint(x: 300, y: 158))
    // The head, along the curve's last direction.
    let angle = atan2(tip.y - 169, tip.x - 325)
    for side in [-1.0, 1.0] {
        let a = angle + .pi + side * 0.55
        path.move(to: CGPoint(x: tip.x + 12 * cos(a), y: tip.y + 12 * sin(a)))
        path.addLine(to: tip)
    }
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(color(0xF4F1FF, 0.9).cgColor)
    ctx.setLineWidth(3)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let base = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = base.cgContext
    // Top-left origin, like Finder's icon positions.
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

    // Deep navy overhead, lightening to indigo towards the bottom, as in the app icon.
    let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                         colors: [color(0x070B22).cgColor, color(0x111A4A).cgColor, color(0x232A6E).cgColor] as CFArray,
                         locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    // Two faint washes of blue and violet.
    blob(ctx, center: CGPoint(x: 540, y: 30), radius: 280, color(0x2F5BD8, 0.3))
    blob(ctx, center: CGPoint(x: 60, y: 340), radius: 260, color(0x5B3FC4, 0.3))
    stars(ctx)
    grain(ctx, scale: scale, alpha: 0.1)

    arrow(ctx)

    // Finder writes the icons' names in black even in Dark Mode, so each sits on a pill of light
    // paper, sized to the name in Finder's 13-point label font.
    for (name, x) in [("MacPaperEngine", 165.0), ("Applications", 435.0)] {
        let width = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width + 20
        paper(CGRect(x: x - width / 2, y: 238, width: width, height: 23))
    }

    // How to open it the first time, since the app isn't notarized, centred on the same paper.
    let text = "First launch: System Settings › Privacy & Security › Open Anyway" as NSString
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: color(0x262A55),
    ]
    let textSize = text.size(withAttributes: attributes)
    let pillWidth = textSize.width + 22
    let pill = NSRect(x: (size.width - pillWidth) / 2, y: 280, width: pillWidth, height: textSize.height + 10)
    paper(pill)
    text.draw(at: NSPoint(x: pill.minX + 11, y: pill.minY + 5), withAttributes: attributes)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try! render(scale: 1).write(to: output.appendingPathComponent("background.png"))
try! render(scale: 2).write(to: output.appendingPathComponent("background@2x.png"))
