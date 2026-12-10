import AppKit
import StickyNotesCore

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// Close enough to count as the same swatch. Rich text stores colors as
    /// generic-RGB components, so a preset read back from a note has the
    /// same numbers in a different color space: compare the raw components
    /// as well as the converted ones.
    func isClose(to other: NSColor, tolerance: CGFloat = 0.02) -> Bool {
        func near(_ a: NSColor, _ b: NSColor) -> Bool {
            abs(a.redComponent - b.redComponent) < tolerance
                && abs(a.greenComponent - b.greenComponent) < tolerance
                && abs(a.blueComponent - b.blueComponent) < tolerance
        }
        if let a = usingType(.componentBased), let b = other.usingType(.componentBased),
           a.colorSpace.colorSpaceModel == .rgb, b.colorSpace.colorSpaceModel == .rgb, near(a, b) {
            return true
        }
        guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return false }
        return near(a, b)
    }
}

extension RGBA {
    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? NSColor.white
        self.init(r: Double(c.redComponent), g: Double(c.greenComponent),
                  b: Double(c.blueComponent), a: Double(c.alphaComponent))
    }

    var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

/// Inks and note colours. A note's stored background picks its colour
/// family (`ColorFamily`), which is what the note shows.
enum Palette {
    /// The stored default ink for body text (shown as `Look.ink`).
    static let defaultText = NSColor(hex: 0x3D362B)

    /// Recommended ink colors for text — muted, readable on the frosted sheet.
    static let inkPresets: [(name: String, color: NSColor)] = [
        ("墨", NSColor(hex: 0x3D362B)),
        ("碳黑", NSColor(hex: 0x262626)),
        ("暖灰", NSColor(hex: 0x7A7468)),
        ("陶红", NSColor(hex: 0xA65A3F)),
        ("松绿", NSColor(hex: 0x4E6B51)),
        ("雾蓝", NSColor(hex: 0x4A6B8A)),
        ("黛紫", NSColor(hex: 0x6B5B7B)),
        ("金褐", NSColor(hex: 0x8A6D3B)),
    ]
    /// The stored ink of completed checklist items (shown as `Look.checkedInk`).
    static let checkedText = NSColor(hex: 0x8F8776)

    static func family(of color: NSColor) -> ColorFamily { ColorFamily(RGBA(color)) }

    /// The note colour where it only marks: dots, ticked boxes.
    static func accent(for color: NSColor) -> NSColor { family(of: color).accent.nsColor }

    /// The note colour as text: its title and open count.
    static func titleInk(for color: NSColor) -> NSColor { family(of: color).titleInk.nsColor }
}

/// User-adjustable defaults applied to every NEW note, kept in the
/// environment's preference store (UserDefaults in production).
enum NoteDefaults {
    private static let defaults: PreferenceStore = AppEnvironment.current.makePreferenceStore()

    static var backgroundRGBA: RGBA {
        guard let arr = defaults.object(forKey: "defaultBackground") as? [Double],
              arr.count == 4 else { return NoteData.defaultBackground }
        return RGBA(r: arr[0], g: arr[1], b: arr[2], a: arr[3])
    }

    static func setBackground(_ color: NSColor) {
        let c = RGBA(color)
        defaults.set([c.r, c.g, c.b, c.a], forKey: "defaultBackground")
    }

    static var font: NSFont {
        let size = (defaults.object(forKey: "defaultFontSize") as? Double) ?? 0
        if let name = defaults.object(forKey: "defaultFontName") as? String, size > 0,
           let font = NSFont(name: name, size: size) {
            return font
        }
        return NSFont.systemFont(ofSize: size > 0 ? CGFloat(size) : 15)
    }

    static func setFont(_ font: NSFont) {
        defaults.set(font.fontName, forKey: "defaultFontName")
        defaults.set(Double(font.pointSize), forKey: "defaultFontSize")
    }

    /// Corner radius for all notes (the page curl folds the rounded corner).
    /// 0 = fully square.
    static var cornerRadius: CGFloat {
        CGFloat((defaults.object(forKey: "cornerRadius") as? Double) ?? 10)
    }

    static func setCornerRadius(_ radius: CGFloat) {
        defaults.set(Double(radius), forKey: "cornerRadius")
    }
}
