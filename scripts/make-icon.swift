import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// Pass --preview for the orange Preview build icon.
let preview = CommandLine.arguments.contains("--preview")
let colors = (preview
    ? [NSColor(srgbRed: 1.0, green: 0.66, blue: 0.25, alpha: 1).cgColor, NSColor(srgbRed: 0.86, green: 0.33, blue: 0.10, alpha: 1).cgColor]
    : [NSColor(srgbRed: 0.42, green: 0.47, blue: 0.98, alpha: 1).cgColor, NSColor(srgbRed: 0.20, green: 0.17, blue: 0.62, alpha: 1).cgColor]) as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

let page = CGRect(x: 250, y: 190, width: 524, height: 650)
let path = CGPath(roundedRect: page, cornerWidth: 70, cornerHeight: 70, transform: nil)
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 50, color: NSColor.black.withAlphaComponent(0.3).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

let config = NSImage.SymbolConfiguration(pointSize: 250, weight: .bold)
if let glyph = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let tinted = NSImage(size: glyph.size, flipped: false) { rect in
        glyph.draw(in: rect)
        NSColor(srgbRed: 0.30, green: 0.32, blue: 0.85, alpha: 1).set()
        rect.fill(using: .sourceAtop)
        return true
    }
    let w = glyph.size.width, h = glyph.size.height
    tinted.draw(in: CGRect(x: (size - w) / 2, y: 400 - h / 2 + 40, width: w, height: h))
}
for (i, width) in [300.0, 380.0, 240.0].enumerated() {
    let bar = CGRect(x: 330, y: 330 - Double(i) * 62, width: width, height: 26)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 13, cornerHeight: 13, transform: nil))
    ctx.setFillColor(NSColor(srgbRed: 0.30, green: 0.32, blue: 0.85, alpha: 0.28).cgColor); ctx.fillPath()
}
image.unlockFocus()
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
