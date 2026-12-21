import Foundation

/// How a note's stored background colour shows: every colour belongs to one
/// of seven families (by hue; near-greys are neutral), and a family is shown
/// through a clear accent (checkboxes, the docked strip's paper) and a darker title ink.
/// The stored colour itself is never rewritten.
public enum ColorFamily: String, CaseIterable, Sendable {
    case neutral, yellow, coral, rose, green, blue, violet

    public init(_ c: RGBA) {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
        let saturation = hi > 0 ? (hi - lo) / hi : 0
        guard saturation >= 0.05, hi > lo else { self = .neutral; return }   // 象牙、云灰 (鼠尾草 is 0.067)
        let d = hi - lo
        var hue: Double
        if hi == c.r { hue = (c.g - c.b) / d }
        else if hi == c.g { hue = 2 + (c.b - c.r) / d }
        else { hue = 4 + (c.r - c.g) / d }
        hue *= 60
        if hue < 0 { hue += 360 }
        switch hue {
        case ..<18, 335...: self = .rose
        case ..<32: self = .coral
        case ..<70: self = .yellow
        case ..<170: self = .green
        case ..<250: self = .blue
        default: self = .violet
        }
    }

    /// The family's colour where it only marks (dots, ticked boxes).
    public var accent: RGBA {
        switch self {
        case .neutral: return RGBA(hex: 0x8A94A0)
        case .yellow: return RGBA(hex: 0xE0A800)
        case .coral: return RGBA(hex: 0xF97316)
        case .rose: return RGBA(hex: 0xF43F5E)
        case .green: return RGBA(hex: 0x34A867)
        case .blue: return RGBA(hex: 0x3B82F6)
        case .violet: return RGBA(hex: 0x8B5CF6)
        }
    }

    /// A deep, still clean shade of the family that reads as text on the
    /// frosted sheet, also when a dark or busy window behind it greys the
    /// sheet (not the accent darkened toward black, which turns warm hues
    /// muddy).
    public var titleInk: RGBA {
        switch self {
        case .neutral: return RGBA(hex: 0x52525B)
        case .yellow: return RGBA(hex: 0x92400E)
        case .coral: return RGBA(hex: 0x9A3412)
        case .rose: return RGBA(hex: 0xA8173F)
        case .green: return RGBA(hex: 0x166534)
        case .blue: return RGBA(hex: 0x1E4FD0)
        case .violet: return RGBA(hex: 0x6B2BD0)
        }
    }

    /// What picking the family stores: the earlier preset of that hue, so
    /// older builds still show the note in a colour of its own.
    public var storedColor: RGBA {
        switch self {
        case .neutral: return RGBA(hex: 0xF0EEE6)   // 象牙
        case .yellow: return RGBA(hex: 0xE8DCC3)    // 曼尼拉
        case .coral: return RGBA(hex: 0xE6CCBB)     // 陶土
        case .rose: return RGBA(hex: 0xE4D0CC)      // 玫瑰灰
        case .green: return RGBA(hex: 0xD6DFD0)     // 鼠尾草
        case .blue: return RGBA(hex: 0xD3DDE6)      // 雾蓝
        case .violet: return RGBA(hex: 0xDCD6E4)    // 薰衣草
        }
    }

    public var name: String {
        switch self {
        case .neutral: return "灰"
        case .yellow: return "黄"
        case .coral: return "橙"
        case .rose: return "红"
        case .green: return "绿"
        case .blue: return "蓝"
        case .violet: return "紫"
        }
    }
}

extension RGBA {
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255,
                  b: Double(hex & 0xFF) / 255, a: alpha)
    }

    /// WCAG relative luminance (sRGB components).
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG contrast ratio between two opaque colours (1…21).
    public func contrast(with other: RGBA) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The line around a note's sheet (and its docked strip): one dark hairline
/// lying just inside the edge and following its corners, the same for every
/// colour family and for pictures. The window's own shadow gives the depth;
/// there is no second, bright inner line.
public enum SheetEdge {
    /// Line width in points.
    public static let width: Double = 0.5
    /// Black at this opacity.
    public static let ink = RGBA(r: 0, g: 0, b: 0, a: 0.10)
    /// How far the line's centre lies inside the edge: its outer side is
    /// the edge itself.
    public static let inset: Double = width / 2

    /// The corner radius of a path inset by `inset` inside a rounded
    /// rectangle with corner radius `radius` and shorter side `side`, so
    /// both stay the same distance apart round the corners too.
    public static func concentricRadius(_ radius: Double, side: Double, inset: Double = inset) -> Double {
        max(0, min(radius, side / 2) - inset)
    }
}
