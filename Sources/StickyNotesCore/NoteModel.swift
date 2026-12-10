import CoreGraphics
import Foundation

// The persisted shape of `notes.json`: a top-level JSON array of `NoteData`.
// Keep it backward AND forward compatible: older builds must still be able
// to read files written by newer ones, so new fields are always optional and
// nothing is renamed or wrapped.

/// A serializable sRGB color.
public struct RGBA: Codable, Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
}

/// A decoration (emoji sticker or washi tape) placed on a note.
/// Position is stored as a fraction of the note's size so it survives resizing.
public struct DecorationData: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String        // "emoji" | "tape"
    public var emoji: String?
    public var fx: Double          // fractional center x (0…1)
    public var fy: Double          // fractional center y (0…1)

    public init(id: String, kind: String, emoji: String?, fx: Double, fy: Double) {
        self.id = id; self.kind = kind; self.emoji = emoji; self.fx = fx; self.fy = fy
    }
}

/// Everything needed to persist and restore a single sticky note.
public struct NoteData: Codable, Equatable, Sendable {
    public var id: String
    public var rtfBase64: String          // Rich text (RTF) content, base64 encoded
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var background: RGBA
    public var opacity: Double
    public var barCollapsed: Bool?        // format bar hidden (older files: nil)
    public var decorations: [DecorationData]?
    public var docked: Bool?              // rolled up into a strip at a screen edge
    /// Which edge a docked note sits at: a `DockEdge` raw value. Missing
    /// (older files) or unknown means the top edge.
    public var dockEdge: String?
    /// Plain-text copy of the content, written on every save so other tools
    /// can read a note without decoding RTF. Read back only when
    /// `rtfBase64` is empty: to replace a note's content from outside, write
    /// `text` and set `rtfBase64` to "".
    public var text: String?
    /// Set while the note is one sheet of a fanned-out stack, so the stack
    /// can be gathered back (also after a restart).
    public var fanOut: FanOutMark?
    /// The note's background picture: a file name in `backgrounds/` next to
    /// notes.json (`PictureStore`). Missing = the plain frosted sheet, so a
    /// note without a picture is written exactly as before.
    public var backgroundImage: String?
    /// The white veil over the picture as set by hand (palette 浓淡),
    /// 0…0.95. Missing = automatic: as strong as the picture needs for the
    /// text to read (`PictureReadability.veil`).
    public var backgroundImageVeil: Double?

    public init(id: String, rtfBase64: String, x: Double, y: Double,
                width: Double, height: Double, background: RGBA, opacity: Double,
                barCollapsed: Bool?, decorations: [DecorationData]?, docked: Bool?,
                dockEdge: String? = nil, text: String? = nil, fanOut: FanOutMark? = nil,
                backgroundImage: String? = nil, backgroundImageVeil: Double? = nil) {
        self.id = id; self.rtfBase64 = rtfBase64
        self.x = x; self.y = y; self.width = width; self.height = height
        self.background = background; self.opacity = opacity
        self.barCollapsed = barCollapsed; self.decorations = decorations; self.docked = docked
        self.dockEdge = dockEdge
        self.text = text
        self.fanOut = fanOut
        self.backgroundImage = backgroundImage
        self.backgroundImageVeil = backgroundImageVeil
    }

    /// The edge this note is docked to, or nil when it is not docked.
    public var dockedEdge: DockEdge? {
        guard docked == true else { return nil }
        return dockEdge.flatMap(DockEdge.init(rawValue:)) ?? .top
    }

    public static let defaultBackground = RGBA(r: 0.9098, g: 0.8627, b: 0.7647, a: 1.0)   // 曼尼拉 #E8DCC3
    public static let defaultSize = CGSize(width: 260, height: 260)

    public static func makeDefault(id: String, at origin: CGPoint,
                                   background: RGBA = defaultBackground) -> NoteData {
        NoteData(
            id: id,
            rtfBase64: "",
            x: Double(origin.x),
            y: Double(origin.y),
            width: Double(defaultSize.width),
            height: Double(defaultSize.height),
            background: background,
            opacity: 1.0,
            barCollapsed: true,
            decorations: [],
            docked: false
        )
    }

    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = Double(newValue.origin.x); y = Double(newValue.origin.y)
            width = Double(newValue.width); height = Double(newValue.height)
        }
    }
}
