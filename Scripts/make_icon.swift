// Renders the app icon (a sticky note with a folded corner and checklist
// marks) at all required sizes and packs them into AppIcon.icns.
//
// Usage: swift Scripts/make_icon.swift <output-dir>
import AppKit
import Foundation

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func render(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    let s = CGFloat(px)
    let inset = s * 0.10
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = s * 0.09
    let fold = s * 0.24

    // Note body: rounded corners except bottom-right, which is cut for the fold.
    let body = NSBezierPath()
    body.move(to: NSPoint(x: r.minX + radius, y: r.minY))
    body.line(to: NSPoint(x: r.maxX - fold, y: r.minY))
    body.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
    body.line(to: NSPoint(x: r.maxX, y: r.maxY - radius))
    body.appendArc(withCenter: NSPoint(x: r.maxX - radius, y: r.maxY - radius),
                   radius: radius, startAngle: 0, endAngle: 90)
    body.line(to: NSPoint(x: r.minX + radius, y: r.maxY))
    body.appendArc(withCenter: NSPoint(x: r.minX + radius, y: r.maxY - radius),
                   radius: radius, startAngle: 90, endAngle: 180)
    body.line(to: NSPoint(x: r.minX, y: r.minY + radius))
    body.appendArc(withCenter: NSPoint(x: r.minX + radius, y: r.minY + radius),
                   radius: radius, startAngle: 180, endAngle: 270)
    body.close()

    // Soft drop shadow behind the note.
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.set()
    color(0xE8DCC3).setFill()
    body.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // Gentle top-light gradient inside the body.
    NSGradient(starting: color(0xE2D3B6), ending: color(0xF0E7D3))?
        .draw(in: body, angle: 90)

    // Folded corner (bottom-right).
    let foldPath = NSBezierPath()
    foldPath.move(to: NSPoint(x: r.maxX - fold, y: r.minY))
    foldPath.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
    foldPath.line(to: NSPoint(x: r.maxX - fold, y: r.minY + fold))
    foldPath.close()
    color(0xCDB894).setFill()
    foldPath.fill()

    // Content marks: a title bar and two checklist rows.
    let ink = color(0x7A6C52, 0.80)
    let barHeight = s * 0.055

    func bar(x: CGFloat, y: CGFloat, w: CGFloat) {
        let rect = NSRect(x: x, y: y, width: w, height: barHeight)
        ink.setFill()
        NSBezierPath(roundedRect: rect, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
    }

    let left = r.minX + s * 0.10
    let boxSize = s * 0.095

    // Title line
    bar(x: left, y: s * 0.685, w: s * 0.42)

    // Row 1: unchecked box + line
    let box1 = NSRect(x: left, y: s * 0.50, width: boxSize, height: boxSize)
    let box1Path = NSBezierPath(roundedRect: box1, xRadius: s * 0.02, yRadius: s * 0.02)
    box1Path.lineWidth = s * 0.022
    ink.setStroke()
    box1Path.stroke()
    bar(x: box1.maxX + s * 0.05, y: box1.midY - barHeight / 2, w: s * 0.34)

    // Row 2: checked box + line
    let box2 = NSRect(x: left, y: s * 0.315, width: boxSize, height: boxSize)
    ink.setFill()
    NSBezierPath(roundedRect: box2, xRadius: s * 0.02, yRadius: s * 0.02).fill()
    let check = NSBezierPath()
    check.move(to: NSPoint(x: box2.minX + boxSize * 0.24, y: box2.minY + boxSize * 0.50))
    check.line(to: NSPoint(x: box2.minX + boxSize * 0.44, y: box2.minY + boxSize * 0.28))
    check.line(to: NSPoint(x: box2.minX + boxSize * 0.78, y: box2.minY + boxSize * 0.72))
    check.lineWidth = s * 0.022
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    NSColor.white.setStroke()
    check.stroke()
    bar(x: box2.maxX + s * 0.05, y: box2.midY - barHeight / 2, w: s * 0.28)

    NSGraphicsContext.current?.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

// Build the .iconset and pack it with iconutil.
let fm = FileManager.default
let outURL = URL(fileURLWithPath: outDir)
let iconset = outURL.appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try! render(px: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(px: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path,
                  "-o", outURL.appendingPathComponent("AppIcon.icns").path]
try! task.run()
task.waitUntilExit()
try? fm.removeItem(at: iconset)

if task.terminationStatus == 0 {
    print("AppIcon.icns written to \(outDir)")
} else {
    print("iconutil failed with status \(task.terminationStatus)")
    exit(1)
}
