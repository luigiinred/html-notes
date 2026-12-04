import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// Pass --preview for the orange Preview build icon.
let preview = CommandLine.arguments.contains("--preview")
let top = preview ? NSColor(srgbRed: 1.0, green: 0.68, blue: 0.27, alpha: 1) : NSColor(srgbRed: 0.42, green: 0.84, blue: 0.47, alpha: 1)
let bottom = preview ? NSColor(srgbRed: 0.86, green: 0.33, blue: 0.10, alpha: 1) : NSColor(srgbRed: 0.05, green: 0.47, blue: 0.33, alpha: 1)
let ink = preview ? NSColor(srgbRed: 0.80, green: 0.36, blue: 0.10, alpha: 1) : NSColor(srgbRed: 0.10, green: 0.55, blue: 0.33, alpha: 1)
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

ctx.translateBy(x: size / 2 + 10, y: size / 2 + 10)
ctx.rotate(by: -.pi / 4)

let leaf = CGMutablePath()
leaf.move(to: CGPoint(x: 0, y: -300))
leaf.addCurve(to: CGPoint(x: 0, y: 330), control1: CGPoint(x: 280, y: -210), control2: CGPoint(x: 200, y: 200))
leaf.addCurve(to: CGPoint(x: 0, y: -300), control1: CGPoint(x: -200, y: 200), control2: CGPoint(x: -280, y: -210))

ctx.setLineCap(.round)
ctx.setShadow(offset: CGSize(width: 12, height: -12), blur: 50, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.setStrokeColor(NSColor.white.cgColor)
ctx.setLineWidth(34)
let stem = CGMutablePath()
stem.move(to: CGPoint(x: 0, y: -280))
stem.addQuadCurve(to: CGPoint(x: -30, y: -420), control: CGPoint(x: 0, y: -380))
ctx.addPath(stem); ctx.strokePath()
ctx.addPath(leaf); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// Veins double as the lines of a page.
ctx.setStrokeColor(ink.withAlphaComponent(0.85).cgColor)
ctx.setLineWidth(22)
let rib = CGMutablePath()
rib.move(to: CGPoint(x: 0, y: -250)); rib.addLine(to: CGPoint(x: 0, y: 250))
ctx.addPath(rib); ctx.strokePath()
ctx.setStrokeColor(ink.withAlphaComponent(0.45).cgColor)
ctx.setLineWidth(18)
for (y, reach) in [(-170.0, 125.0), (-60.0, 130.0), (50.0, 110.0), (150.0, 70.0)] {
    for side in [-1.0, 1.0] {
        let vein = CGMutablePath()
        vein.move(to: CGPoint(x: 0, y: y))
        vein.addQuadCurve(to: CGPoint(x: side * reach, y: y + reach * 0.95), control: CGPoint(x: side * reach * 0.6, y: y + reach * 0.25))
        ctx.addPath(vein)
    }
}
ctx.strokePath()

image.unlockFocus()
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
