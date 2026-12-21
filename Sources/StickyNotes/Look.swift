import AppKit
import StickyNotesCore

/// How notes are drawn: a frosted sheet over whatever lies behind it, the
/// note's colour as an accent (title, checkboxes, docked strip), system type,
/// and controls that appear only while the pointer is over the note.
///
/// Drawing only: stored background colours, fonts and inks are never
/// rewritten. `DisplayStyle` maps them to what is shown and back.
enum Look {
    static let headerHeight: CGFloat = 22
    static let textInset = NSSize(width: 14, height: 2)
    /// How deep a docked note's strip is: its edge of paper and the
    /// stack's sheets under it (`PaperEdge`).
    static let stripThickness: CGFloat = PaperEdge.thickness
    /// White laid over the frosted material. High enough that text stays
    /// clear over busy windows, photos and dark wallpapers; what lies behind
    /// still shows through as soft colour.
    static let wash: CGFloat = {
        #if DEBUG
        // Scripted readability shots compare washes.
        if let v = ProcessInfo.processInfo.environment["STICKYNOTES_WASH"].flatMap(Double.init) { return CGFloat(v) }
        #endif
        return 0.72
    }()
    static let ink = PictureReadability.bodyInk.nsColor          // 1D1D1F
    static let checkedInk = NSColor(hex: 0x8E8E93)
    static let iconTint = NSColor(hex: 0x6E6E73)
    /// The controls on a picture: darker, with a faint pad under them where
    /// the picture is veiled less than they need (`GlassTintView`).
    static let pictureIconTint = PictureReadability.controlInk.nsColor
    /// The strips a picture note keeps veiled enough for its controls: the
    /// header at the top, the toolbar and the grip at the bottom, each
    /// fading out over `controlBandFade` toward the text.
    static let controlBandTop: CGFloat = headerHeight + 2
    static let controlBandBottom: CGFloat = 26
    static let controlBandFade: CGFloat = 10
    static let boxStroke = NSColor(hex: 0x98989D)
    /// An open checkbox on a picture: darker, so it holds 3:1 there.
    static let pictureBoxStroke = PictureReadability.boxStroke.nsColor
    /// The back of the page while its corner is lifted.
    static let backside = NSColor(white: 0.975, alpha: 1)
    static let lineHeight: CGFloat = 1.1
    /// Shown sizes, relative to the stored ones.
    static let bodySizeDelta: CGFloat = -1.5
    static let titleSizeDelta: CGFloat = -1
    static let titleWeight: NSFont.Weight = .semibold
    static let maxRadius: CGFloat = 16

    /// The corner radius of every note (palette 圆角 slider).
    static var radius: CGFloat { min(maxRadius, max(0, NoteDefaults.cornerRadius)) }

    static func sheetPath(in rect: NSRect) -> NSBezierPath {
        let r = min(radius, min(rect.width, rect.height) / 2)
        return NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
    }

    /// The hairline round a sheet or strip (`SheetEdge`).
    static let edgeInk = SheetEdge.ink.nsColor

    /// `SheetEdge`'s hairline for a sheet filling `rect`: just inside the
    /// edge, its corners concentric with the sheet's.
    static func edgePath(in rect: NSRect) -> NSBezierPath {
        let inset = CGFloat(SheetEdge.inset)
        let r = CGFloat(SheetEdge.concentricRadius(Double(radius), side: Double(min(rect.width, rect.height))))
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: r, yRadius: r)
        path.lineWidth = CGFloat(SheetEdge.width)
        return path
    }

    private static let preferences = AppEnvironment.current.makePreferenceStore()

    /// Notes are shown in the system font (their own fonts stay stored);
    /// off = every note shows the fonts it is stored in.
    static var showsSystemFont: Bool {
        get { (preferences.object(forKey: "systemFont") as? Bool) ?? true }
        set { preferences.set(newValue, forKey: "systemFont") }
    }
}

extension NSAttributedString.Key {
    /// Kept on shown text so saving restores exactly what was loaded, even
    /// after the text system swaps in fallback fonts (e.g. PingFang for CJK
    /// set in the system font). Never written to disk.
    static let storedFont = NSAttributedString.Key("StickyNotes.storedFont")
    static let storedColor = NSAttributedString.Key("StickyNotes.storedColor")   // NSColor, or NSNull = none
    static let shownColor = NSAttributedString.Key("StickyNotes.shownColor")
    static let storedLineHeight = NSAttributedString.Key("StickyNotes.storedLineHeight")
}

/// Maps a note's stored rich text to how it is shown, and back. Stored
/// fonts, inks and line heights come back unchanged; only edits made on
/// screen (font menu, ink menu, checking items) change what is stored.
///
/// Every font or ink handed out for display is remembered with the stored
/// one it stands for, so saving writes back exactly what was loaded. Text
/// typed on screen inherits display attributes and maps back the same way.
final class DisplayStyle {
    /// The note's title colour (its family's title ink).
    let titleInk: NSColor
    private let systemFont: Bool
    /// Fallback for text that carries no `.storedFont` (e.g. built fresh).
    private var fontsBack: [String: NSFont] = [:]
    /// Pairs registered for the new-note font only: the note's real text
    /// takes them over (typing then maps back to the note's own font).
    private var provisional = Set<String>()

    static let hiddenKeys: [NSAttributedString.Key] = [.storedFont, .storedColor, .shownColor, .storedLineHeight]

    init(titleInk: NSColor, defaultFont: NSFont) {
        self.titleInk = titleInk
        self.systemFont = Look.showsSystemFont
        for title in [true, false] {
            let shown = displayFont(for: defaultFont, title: title)
            if shown != defaultFont { provisional.insert(Self.key(shown)) }
        }
    }

    var ink: NSColor { Look.ink }
    var checkedInk: NSColor { Look.checkedInk }

    private static func key(_ f: NSFont) -> String { "\(f.fontName)|\(f.pointSize)" }

    /// The font shown for `stored`.
    func displayFont(for stored: NSFont, title: Bool) -> NSFont {
        guard systemFont else { return stored }
        let traits = NSFontManager.shared.traits(of: stored)
        let size = max(6, stored.pointSize + (title ? Look.titleSizeDelta : Look.bodySizeDelta))
        var weight: NSFont.Weight = title ? Look.titleWeight : .regular
        if traits.contains(.boldFontMask) { weight = title ? .heavy : .semibold }
        var shown = NSFont.systemFont(ofSize: size, weight: weight)
        if traits.contains(.italicFontMask) {
            shown = NSFontManager.shared.convert(shown, toHaveTrait: .italicFontMask)
        }
        let k = Self.key(shown)
        if fontsBack[k] == nil || provisional.remove(k) != nil { fontsBack[k] = stored }
        return shown
    }

    /// Attributes for text typed where nothing precedes it.
    func typingAttributes(storedFont: NSFont, title: Bool) -> [NSAttributedString.Key: Any] {
        let shownFont = displayFont(for: storedFont, title: title)
        let shownColor = displayColor(for: nil, title: title) ?? Palette.defaultText
        var a: [NSAttributedString.Key: Any] = [.font: shownFont, .foregroundColor: shownColor,
                                                .storedColor: Palette.defaultText, .shownColor: shownColor]
        if shownFont != storedFont { a[.storedFont] = storedFont }
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = Look.lineHeight
        a[.paragraphStyle] = p
        a[.storedLineHeight] = 0.0
        return a
    }

    /// A font change (bold, size…) made on screen, applied to the stored
    /// font the text stands for. Returns the new shown and stored fonts.
    func changedFont(shown: NSFont, stored: NSFont?, title: Bool,
                     _ change: (NSFont) -> NSFont) -> (shown: NSFont, stored: NSFont?) {
        guard systemFont else { return (change(shown), nil) }
        let base = stored ?? fontsBack[Self.key(shown)] ?? shown
        let newStored = change(base)
        return (displayFont(for: newStored, title: title), newStored)
    }

    /// The default ink shows as near-black (titles in the note's colour),
    /// the dimmed "done" ink as grey; every other ink as stored.
    func displayColor(for stored: NSColor?, title: Bool) -> NSColor? {
        let c = stored ?? Palette.defaultText
        if c.isClose(to: Palette.defaultText, tolerance: 0.004) { return title ? titleInk : Look.ink }
        if c.isClose(to: Palette.checkedText, tolerance: 0.004) { return Look.checkedInk }
        return stored
    }

    /// The stored ink for a shown ink without a remembered original.
    private func storedColor(for shown: NSColor) -> NSColor? {
        if shown.isClose(to: titleInk, tolerance: 0.004) { return Palette.defaultText }
        if shown.isClose(to: Look.ink, tolerance: 0.004) { return Palette.defaultText }
        if shown.isClose(to: Look.checkedInk, tolerance: 0.004) { return Palette.checkedText }
        return nil
    }

    /// Stored rich text → what is shown.
    func toDisplay(_ stored: NSAttributedString, fallbackFont: NSFont) -> NSAttributedString {
        guard stored.length > 0 else { return stored }
        let m = NSMutableAttributedString(attributedString: stored)
        let whole = NSRange(location: 0, length: m.length)
        let titleEnd = NSMaxRange((m.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
        func pieces(_ r: NSRange) -> [(NSRange, Bool)] {
            if r.location < titleEnd, NSMaxRange(r) > titleEnd {
                return [(NSRange(location: r.location, length: titleEnd - r.location), true),
                        (NSRange(location: titleEnd, length: NSMaxRange(r) - titleEnd), false)]
            }
            return [(r, r.location < titleEnd)]
        }
        if systemFont {
            m.enumerateAttribute(.font, in: whole) { value, range, _ in
                let original = (value as? NSFont) ?? fallbackFont
                for (r, title) in pieces(range) {
                    m.addAttributes([.font: displayFont(for: original, title: title), .storedFont: original], range: r)
                }
            }
        }
        m.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            let original = value as? NSColor
            for (r, title) in pieces(range) {
                guard let shown = displayColor(for: original, title: title), shown !== original else { continue }
                m.addAttributes([.foregroundColor: shown, .storedColor: original ?? NSNull(), .shownColor: shown], range: r)
            }
        }
        m.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let p = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
            let original = p.lineHeightMultiple
            p.lineHeightMultiple = Look.lineHeight
            m.addAttributes([.paragraphStyle: p.copy(), .storedLineHeight: Double(original)], range: range)
        }
        Checklist.normalizeParagraphs(in: m, titleGap: true)
        return m
    }

    /// What is shown → stored rich text.
    func toStored(_ shown: NSAttributedString) -> NSAttributedString {
        guard shown.length > 0 else { return shown }
        let m = NSMutableAttributedString(attributedString: shown)
        let whole = NSRange(location: 0, length: m.length)
        if systemFont {
            m.enumerateAttributes(in: whole) { attrs, range, _ in
                if let back = attrs[.storedFont] as? NSFont {
                    m.addAttribute(.font, value: back, range: range)
                } else if let f = attrs[.font] as? NSFont, let back = fontsBack[Self.key(f)] {
                    m.addAttribute(.font, value: back, range: range)
                }
            }
        }
        m.enumerateAttributes(in: whole) { attrs, range, _ in
            guard let current = attrs[.foregroundColor] as? NSColor else { return }
            if let was = attrs[.shownColor] as? NSColor, current.isClose(to: was, tolerance: 0.004) {
                // Untouched: exactly what was loaded (or no ink at all).
                if let original = attrs[.storedColor] as? NSColor {
                    m.addAttribute(.foregroundColor, value: original, range: range)
                } else {
                    m.removeAttribute(.foregroundColor, range: range)
                }
            } else if let back = storedColor(for: current) {
                m.addAttribute(.foregroundColor, value: back, range: range)
            }
        }
        m.enumerateAttributes(in: whole) { attrs, range, _ in
            guard let p = attrs[.paragraphStyle] as? NSParagraphStyle, p.lineHeightMultiple == Look.lineHeight else { return }
            let q = p.mutableCopy() as! NSMutableParagraphStyle
            q.lineHeightMultiple = CGFloat((attrs[.storedLineHeight] as? Double) ?? 0)
            m.addAttribute(.paragraphStyle, value: q.copy(), range: range)
        }
        for k in Self.hiddenKeys { m.removeAttribute(k, range: whole) }
        // Item indents and spacing follow the stored fonts.
        Checklist.normalizeParagraphs(in: m)
        return m
    }
}
