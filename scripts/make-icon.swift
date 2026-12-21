// Renders the WhisperMax app icon to a 1024x1024 PNG.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: an 824pt rounded square centered on the 1024 canvas, with a soft drop shadow.
let inset: CGFloat = 100
let tile = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(path)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(path)
ctx.clip()
let space = CGColorSpaceCreateDeviceRGB()
let background = CGGradient(colorsSpace: space, colors: [
    NSColor(srgbRed: 0.42, green: 0.33, blue: 0.98, alpha: 1).cgColor,
    NSColor(srgbRed: 0.16, green: 0.12, blue: 0.52, alpha: 1).cgColor,
    NSColor(srgbRed: 0.07, green: 0.06, blue: 0.24, alpha: 1).cgColor,
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
// Soft glow behind the waveform.
let glow = CGGradient(colorsSpace: space, colors: [
    NSColor(srgbRed: 0.55, green: 0.85, blue: 1, alpha: 0.35).cgColor,
    NSColor(srgbRed: 0.55, green: 0.85, blue: 1, alpha: 0).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: size / 2, y: size / 2), startRadius: 0,
                       endCenter: CGPoint(x: size / 2, y: size / 2), endRadius: 380, options: [])
ctx.restoreGState()

// Waveform bars.
let heights: [CGFloat] = [0.22, 0.42, 0.68, 0.95, 0.62, 0.82, 0.5, 0.3]
let barWidth: CGFloat = 46
let gap: CGFloat = 30
let total = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
var x = (size - total) / 2
let maxHeight: CGFloat = 480
for h in heights {
    let barHeight = max(barWidth, maxHeight * h)
    let rect = CGRect(x: x, y: size / 2 - barHeight / 2, width: barWidth, height: barHeight)
    let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
    ctx.saveGState()
    ctx.addPath(bar)
    ctx.clip()
    let fill = CGGradient(colorsSpace: space, colors: [
        NSColor.white.cgColor,
        NSColor(srgbRed: 0.78, green: 0.9, blue: 1, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(fill, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    ctx.restoreGState()
    x += barWidth + gap
}

// Thin highlight on the tile edge.
ctx.addPath(path)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
ctx.setLineWidth(3)
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
