// Draws the background pictures the tests and the showcase use, all made
// from code (no photos): a bright sky, a dark night, a busy pattern and a
// page of dense print.
//
//   swift Scripts/make_test_pictures.swift Tests/StickyNotesCoreTests/Resources/pictures
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let width = 1200, height = 1500

/// A small deterministic random generator, so the pictures never change.
struct Random {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

func picture(_ name: String, quality: Double = 0.86, _ draw: (NSRect) -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality])!
    try data.write(to: outDir.appendingPathComponent("\(name).jpg"))
    print("wrote \(name).jpg (\(data.count / 1024) KB)")
}

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// 亮图: a pale morning sky with soft light discs.
try picture("bright") { rect in
    NSGradient(colors: [rgb(0.78, 0.88, 0.98), rgb(0.93, 0.95, 0.99), rgb(1.0, 0.95, 0.86)],
               atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: rect, angle: -90)
    var rnd = Random(state: 3)
    for _ in 0..<26 {
        let r = rnd.range(60, 220)
        let c = NSRect(x: rnd.range(-80, 1200), y: rnd.range(-80, 1500), width: r, height: r)
        let tint = [rgb(1, 1, 1, 0.45), rgb(1.0, 0.86, 0.80, 0.35), rgb(0.82, 0.90, 1.0, 0.40)][Int(rnd.next() * 3)]
        NSGradient(colors: [tint, tint.withAlphaComponent(0)])!
            .draw(fromCenter: NSPoint(x: c.midX, y: c.midY), radius: 0, toCenter: NSPoint(x: c.midX, y: c.midY), radius: r / 2, options: [])
    }
}

// 暗图: a night sky, a glowing moon, stars and grain.
try picture("dark") { rect in
    NSGradient(colors: [rgb(0.02, 0.03, 0.08), rgb(0.06, 0.08, 0.20), rgb(0.12, 0.10, 0.24)],
               atLocations: [0, 0.6, 1], colorSpace: .sRGB)!.draw(in: rect, angle: 90)
    let moon = NSRect(x: 760, y: 1080, width: 220, height: 220)
    let glow = NSPoint(x: moon.midX, y: moon.midY)
    NSGradient(colors: [rgb(0.95, 0.93, 0.80, 0.55), rgb(0.95, 0.93, 0.80, 0)])!
        .draw(fromCenter: glow, radius: 100, toCenter: glow, radius: 300, options: [])
    rgb(0.97, 0.95, 0.86).setFill()
    NSBezierPath(ovalIn: moon).fill()
    var rnd = Random(state: 5)
    for _ in 0..<420 {
        let s = rnd.range(1.5, 5)
        rgb(1, 1, 1, rnd.range(0.4, 1)).setFill()
        NSBezierPath(ovalIn: NSRect(x: rnd.range(0, 1200), y: rnd.range(0, 1500), width: s, height: s)).fill()
    }
    // Hills.
    rgb(0.01, 0.01, 0.03).setFill()
    let hills = NSBezierPath()
    hills.move(to: .zero)
    for x in stride(from: 0.0, through: 1200, by: 40) {
        hills.line(to: NSPoint(x: x, y: 260 + 90 * sin(x / 170) + 40 * sin(x / 53)))
    }
    hills.line(to: NSPoint(x: 1200, y: 0))
    hills.close()
    hills.fill()
}

// 花图: saturated tiles, circles and stripes in every hue, light and dark.
try picture("busy") { rect in
    var rnd = Random(state: 9)
    let palette = [rgb(0.96, 0.26, 0.21), rgb(1.0, 0.76, 0.03), rgb(0.13, 0.59, 0.95), rgb(0.30, 0.69, 0.31),
                   rgb(0.61, 0.15, 0.69), rgb(0.05, 0.05, 0.08), rgb(1, 1, 1), rgb(1.0, 0.44, 0.67), rgb(0.0, 0.74, 0.83)]
    let tile = 100.0
    for row in 0..<15 {
        for col in 0..<12 {
            let r = NSRect(x: Double(col) * tile, y: Double(row) * tile, width: tile, height: tile)
            palette[Int(rnd.next() * Double(palette.count))].setFill()
            r.fill()
            let c = palette[Int(rnd.next() * Double(palette.count))]
            c.setFill()
            switch Int(rnd.next() * 3) {
            case 0: NSBezierPath(ovalIn: r.insetBy(dx: 14, dy: 14)).fill()
            case 1:
                for i in 0..<5 { NSRect(x: r.minX, y: r.minY + Double(i) * 20, width: tile, height: 9).fill() }
            default:
                let t = NSBezierPath()
                t.move(to: NSPoint(x: r.minX, y: r.minY)); t.line(to: NSPoint(x: r.maxX, y: r.minY))
                t.line(to: NSPoint(x: r.midX, y: r.maxY)); t.close(); t.fill()
            }
        }
    }
}

// 文字密集图: a page of small print, headlines and a dark sidebar.
try picture("text", quality: 0.5) { rect in
    rgb(0.98, 0.97, 0.94).setFill()
    rect.fill()
    var rnd = Random(state: 13)
    let words = ["季度", "报告", "进度", "风险", "预算", "上线", "测试", "Q4", "iOS", "版本", "数据", "留存",
                 "用户", "反馈", "延期", "已完成", "复盘", "会议", "2026", "12,480", "需求", "设计", "验收"]
    func line(_ y: Double, _ x0: Double, _ x1: Double, _ size: Double, _ color: NSColor, bold: Bool = false) {
        var x = x0
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        while x < x1 {
            let w = NSAttributedString(string: words[Int(rnd.next() * Double(words.count))] + " ",
                                       attributes: [.font: font, .foregroundColor: color])
            w.draw(at: NSPoint(x: x, y: y))
            x += w.size().width
        }
    }
    rgb(0.10, 0.12, 0.16).setFill()
    NSRect(x: 820, y: 0, width: 380, height: 1500).fill()
    var y = 1430.0
    while y > 20 {
        if Int(rnd.next() * 9) == 0 {
            line(y - 14, 30, 790, 40, rgb(0.05, 0.05, 0.05), bold: true); y -= 56
        } else {
            line(y, 30, 790, 22, rgb(0.15, 0.15, 0.15)); y -= 30
        }
    }
    y = 1440
    while y > 20 { line(y, 840, 1190, 20, rgb(0.92, 0.92, 0.95)); y -= 28 }
}
