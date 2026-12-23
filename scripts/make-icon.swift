// Renders the amusic app icon and writes app/Resources/AppIcon.icns.
//
//   swift scripts/make-icon.swift
//
// Design: macOS rounded-square plate (824 pt on a 1024 pt canvas, Apple's icon
// grid) with a pink→violet gradient, a white waveform and a download arrow.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appending(path: "app/Resources")
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, colors: [NSColor] = [.white]) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(.init(paletteColors: colors))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        fatalError("missing SF Symbol \(name)")
    }
    return img
}

/// Draws the icon on a 1024 pt canvas. Only call with 1024: see `scaled`.
func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    // Plate with a soft drop shadow.
    let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
    let path = NSBezierPath(roundedRect: plate, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [
        NSColor(red: 1.00, green: 0.33, blue: 0.45, alpha: 1),
        NSColor(red: 0.96, green: 0.20, blue: 0.55, alpha: 1),
        NSColor(red: 0.62, green: 0.22, blue: 0.96, alpha: 1),
    ])!.draw(in: plate, angle: -55)
    // Gentle highlight on the upper half for depth.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: plate.minX, y: plate.midY, width: plate.width, height: plate.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Waveform, slightly above centre.
    let wave = symbol("waveform", pointSize: 270, weight: .semibold)
    let ws = wave.size
    wave.draw(in: NSRect(x: 512 - ws.width / 2, y: 600 - ws.height / 2, width: ws.width, height: ws.height))

    // Download arrow in a white-ringed badge at the bottom.
    // Palette layers: the arrow (deep pink) on a white disc.
    let arrow = symbol("arrow.down.circle.fill", pointSize: 170, weight: .bold,
                       colors: [NSColor(red: 0.85, green: 0.14, blue: 0.52, alpha: 1), .white])
    let asz = arrow.size
    let arrowRect = NSRect(x: 512 - asz.width / 2, y: 290 - asz.height / 2, width: asz.width, height: asz.height)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = NSColor(red: 0.35, green: 0.05, blue: 0.45, alpha: 0.45)
    glow.shadowBlurRadius = 18
    glow.shadowOffset = NSSize(width: 0, height: -6)
    glow.set()
    arrow.draw(in: arrowRect)
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Downscales the 1024 px master. Rendering each size directly is wrong:
/// NSShadow blur and offset are in device pixels, so at 32-128 px the shadows
/// swallow the artwork.
func scaled(_ master: NSBitmapImageRep, to pixels: Int) -> Data {
    if pixels == master.pixelsWide { return master.representation(using: .png, properties: [:])! }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .copy,
                fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let masterData = render(pixels: 1024)
let master = NSBitmapImageRep(data: masterData)!
try masterData.write(to: out.appending(path: "AppIcon.png"))
let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
for (pt, scale) in sizes {
    let name = scale == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
    try scaled(master, to: pt * scale).write(to: iconset.appending(path: name))
}

let icns = out.appending(path: "AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try p.run()
p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard p.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote \(icns.path)")
