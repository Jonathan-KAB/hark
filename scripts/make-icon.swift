// Renders the app icon (a waveform on a gradient squircle) to a 1024px PNG.
// usage: swift scripts/make-icon.swift <out.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.36, green: 0.27, blue: 0.95, alpha: 1),
                    NSColor(red: 0.10, green: 0.62, blue: 0.93, alpha: 1)])!
    .draw(in: shape, angle: -60)

NSColor.white.setFill()
let heights: [CGFloat] = [0.18, 0.36, 0.62, 0.44, 0.78, 0.52, 0.30, 0.48, 0.22]
let barW: CGFloat = 46, gap: CGFloat = 26
let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
var x = (size - total) / 2
for h in heights {
    let bh = (size - inset * 2) * h * 0.85
    NSBezierPath(roundedRect: NSRect(x: x, y: (size - bh) / 2, width: barW, height: bh),
                 xRadius: barW / 2, yRadius: barW / 2).fill()
    x += barW + gap
}

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
