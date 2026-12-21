import AppKit
import StickyNotesCore

/// Upright vertical text (竖排) for strips docked at a side edge: CJK
/// characters stand upright one under another, Latin runs turn sideways
/// (reading top to bottom), all in one centred column.
enum VerticalText {
    private enum Piece { case upright(String), sideways(String) }

    private static func isUpright(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { $0.value >= 0x2E80 }
    }

    private static func pieces(_ text: String) -> [Piece] {
        var result: [Piece] = []
        var run = ""
        for ch in text {
            if isUpright(ch) {
                if !run.isEmpty { result.append(.sideways(run)); run = "" }
                result.append(.upright(String(ch)))
            } else {
                run.append(ch)
            }
        }
        if !run.isEmpty { result.append(.sideways(run)) }
        return result
    }

    private static func length(_ piece: Piece, _ attrs: [NSAttributedString.Key: Any], em: CGFloat) -> CGFloat {
        switch piece {
        case .upright: return em
        case .sideways(let s): return ceil(NSAttributedString(string: s, attributes: attrs).size().width)
        }
    }

    /// How long a column `text` makes.
    static func columnLength(_ text: String, _ attrs: [NSAttributedString.Key: Any]) -> CGFloat {
        let em = ((attrs[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 10)).pointSize + 1
        return pieces(text).reduce(0) { $0 + length($1, attrs, em: em) }
    }

    /// Draws `string` as one column centred in `rect`, cut short with "…"
    /// when it would not fit.
    static func draw(_ string: String, attributes attrs: [NSAttributedString.Key: Any], centeredIn rect: NSRect) {
        guard rect.height > 4 else { return }
        let em = ((attrs[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 10)).pointSize + 1
        var text = string
        while columnLength(text, attrs) > rect.height, text.count > 1 {
            text = String(text.dropLast(text.hasSuffix("…") ? 2 : 1)) + "…"
        }
        var y = rect.midY + min(rect.height, columnLength(text, attrs)) / 2   // top of the column
        for piece in pieces(text) {
            let step = length(piece, attrs, em: em)
            switch piece {
            case .upright(let s):
                let a = NSAttributedString(string: s, attributes: attrs)
                let size = a.size()
                a.draw(at: NSPoint(x: rect.midX - size.width / 2, y: y - step / 2 - size.height / 2))
            case .sideways(let s):
                let a = NSAttributedString(string: s, attributes: attrs)
                let size = a.size()
                NSGraphicsContext.saveGraphicsState()
                let t = NSAffineTransform()
                t.translateX(by: rect.midX, yBy: y)
                t.rotate(byDegrees: -90)
                t.concat()
                a.draw(at: NSPoint(x: 0, y: -size.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            }
            y -= step
        }
    }
}

/// Borderless window that can still take keyboard focus.
final class NotePanel: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// A click anywhere on the sheet but its 收回 badge picks it (a stack
    /// spread out puts the picked sheet on top), even when it is key already.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let c = windowController as? NoteWindowController,
           let hit = contentView?.hitTest(event.locationInWindow), !hit.isDescendant(of: c.stackBadge) {
            c.coordinator?.notePicked(c)
        }
        super.sendEvent(event)
    }
}

/// The light veil laid over the screen behind a stack spread out for a
/// look (`AppDelegate.spreadStack`). A click on it puts the stack back.
final class DimView: NSView {
    var dim: CGFloat = 0.15
    var onClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(dim).setFill()
        dirtyRect.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

/// Small borderless icon button with a soft rounded highlight on hover and
/// press — the only visual feedback the note's controls need.
final class HoverButton: NSButton {
    private var hovering = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryPushIn)
        (cell as? NSButtonCell)?.highlightsBy = []
        focusRingType = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || isHighlighted {
            NSColor.black.withAlphaComponent(isHighlighted ? 0.12 : 0.06).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        super.draw(dirtyRect)
    }
}

/// The text-color control in the format bar: a small ink dot showing the
/// color at the caret. Clicking opens the recommended inks.
final class InkButton: NSButton {
    var color: NSColor = Palette.defaultText { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryPushIn)
        (cell as? NSButtonCell)?.highlightsBy = []
        focusRingType = .none
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || isHighlighted {
            NSColor.black.withAlphaComponent(isHighlighted ? 0.12 : 0.06).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        let d: CGFloat = 12
        let dot = NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        color.setFill()
        NSBezierPath(ovalIn: dot).fill()
        NSColor.black.withAlphaComponent(0.18).setStroke()
        let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.25, dy: 0.25))
        ring.lineWidth = 0.5
        ring.stroke()
    }
}

/// Scroll view that never shows a scroller, vertical or horizontal, whatever
/// the system setting (always show, a mouse attached): long text still
/// scrolls by trackpad, wheel, keys and drag-selecting, and follows the
/// insertion point. Overlay style, so no gutter is ever reserved either.
final class BarlessScrollView: NSScrollView {
    override var hasVerticalScroller: Bool {
        get { false }
        set { super.hasVerticalScroller = false }
    }
    override var hasHorizontalScroller: Bool {
        get { false }
        set { super.hasHorizontalScroller = false }
    }
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
    override func flashScrollers() {}
}

/// The strip along the top of a note. Dragging it moves the WHOLE stack
/// this note belongs to (all exactly-aligned notes); dragging the note body
/// below moves just this sheet.
final class HeaderDragView: NSView {
    weak var controller: NoteWindowController?
    private var startMouse: NSPoint?
    private var startOrigins: [(NSWindow, NSPoint)] = []

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startOrigins = controller?.beginStackDrag() ?? []
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startMouse else { return }
        NSCursor.closedHand.set()
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x
        let dy = now.y - start.y
        for (window, origin) in startOrigins {
            window.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        let moved = startMouse.map { NSEvent.mouseLocation != $0 } ?? false
        startMouse = nil
        startOrigins = []
        controller?.endStackDrag(moved: moved)
        window?.invalidateCursorRects(for: self)
    }
}

/// The grip in a sheet's bottom-right corner: a square of
/// `StackLayout.resizeGripSide` points, always shown as three short lines
/// (darker under the pointer). Dragging it resizes the note, and every
/// sheet stacked with it, from that corner; the top-left corner stays put.
final class ResizeGripView: NSView {
    weak var controller: NoteWindowController?
    var ink: NSColor = Look.iconTint { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }
    private var startMouse: NSPoint?
    private var startFrames: [(NSWindow, NSRect)] = []

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        if #available(macOS 15.0, *) {
            addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
        } else {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { if startMouse == nil { hovering = false } }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startFrames = controller?.beginResize() ?? []
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startMouse, let minimum = window?.minSize else { return }
        let now = NSEvent.mouseLocation
        let frames = StackLayout.resized(startFrames.map(\.1), dx: now.x - start.x, dy: now.y - start.y, minimum: minimum)
        for ((w, _), f) in zip(startFrames, frames) { w.setFrame(f, display: true) }
    }

    override func mouseUp(with event: NSEvent) {
        startMouse = nil
        startFrames = []
        controller?.endResize()
        hovering = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        let corner = NSPoint(x: bounds.maxX - 5, y: bounds.minY + 5)
        for k: CGFloat in [4, 8, 12] {
            path.move(to: NSPoint(x: corner.x - k, y: corner.y))
            path.line(to: NSPoint(x: corner.x, y: corner.y + k))
        }
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        ink.withAlphaComponent(hovering ? 0.9 : 0.45).setStroke()
        path.stroke()
    }
}

/// Invisible hit area over the note's bottom-left corner.
/// Hovering lifts the corner slightly; dragging follows the mouse like a
/// reading app's page turn, and dragging far enough tears the note off.
final class CornerGrabView: NSView {
    weak var controller: NoteWindowController?
    private var dragging = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        if !dragging { controller?.curlHint(true) }
    }

    override func mouseExited(with event: NSEvent) {
        if !dragging { controller?.curlHint(false) }
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        controller?.curlFollow(pointInWindow: event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        controller?.curlRelease()
    }
}

/// Roller-shutter stand-in shown while a note is docked at a screen edge.
/// Draws a snapshot of the note pinned to the side AWAY from the edge, so
/// shrinking the window toward the edge rolls the sheet into it like a
/// shutter door; what remains is the note's edge of paper flush with the
/// screen edge (`PaperEdge`): the top sheet's title in the note's colour,
/// the stack's other sheets showing underneath, and the stack's size.
/// Hovering rolls it back out.
final class ShutterView: NSView {
    weak var controller: NoteWindowController?
    var image: NSImage? { didSet { needsDisplay = true } }
    var edge: DockEdge = .top { didSet { needsDisplay = true } }
    /// The note's colour family: the paper's tint and the title's ink.
    var family: ColorFamily = .neutral { didSet { needsDisplay = true } }
    /// The full (docked) frame of the note, in screen coordinates: the
    /// snapshot keeps its place along the edge while the strip shrinks.
    var fullFrame: NSRect = .zero
    /// What the strip holds: the top sheet's title and how many sheets.
    var title = "" { didSet { needsDisplay = true } }
    var sheetCount = 1 { didSet { needsDisplay = true } }

    private var thickness: CGFloat { Look.stripThickness }
    static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    /// The resting strip inside the current bounds: against the far side.
    var railRect: NSRect {
        let t = thickness
        switch edge {
        case .top: return NSRect(x: 0, y: 0, width: bounds.width, height: min(t, bounds.height))
        case .bottom: return NSRect(x: 0, y: max(0, bounds.height - t), width: bounds.width, height: min(t, bounds.height))
        case .left: return NSRect(x: max(0, bounds.width - t), y: 0, width: min(t, bounds.width), height: bounds.height)
        case .right: return NSRect(x: 0, y: 0, width: min(t, bounds.width), height: bounds.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Snapshot pinned to the far side: as that side moves toward the
        // edge, the sheet slides into the edge and vanishes. Once rolled
        // up, only the edge of paper shows.
        let depth = edge.runsHorizontally ? bounds.height : bounds.width
        if let image, depth > thickness + 0.5 {
            let here = window?.frame ?? .zero
            var origin = NSPoint(x: fullFrame.minX - here.minX, y: fullFrame.minY - here.minY)
            switch edge {
            case .top: origin.y = 0
            case .bottom: origin.y = bounds.height - image.size.height
            case .left: origin.x = bounds.width - image.size.width
            case .right: origin.x = 0
            }
            if fullFrame == .zero { origin = edge.runsHorizontally ? NSPoint(x: 0, y: origin.y) : NSPoint(x: origin.x, y: 0) }
            image.draw(in: NSRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
        }
        drawPaper()
    }

    private var name: String { title.isEmpty ? "便签" : title }

    /// The note's edge of paper (`PaperEdge`): the stack's sheets under
    /// the top one first, then the top sheet with the title in the
    /// family's title ink and, for a stack, how many sheets.
    private func drawPaper() {
        let rail = railRect
        guard rail.width > 2, rail.height > 2 else { return }
        let sheets = PaperEdge.sheets(in: rail, edge: edge, sheetCount: sheetCount)
        for (i, sheet) in sheets.enumerated() {
            let depth = sheets.count - 1 - i
            guard sheet.width > 1, sheet.height > 1 else { continue }
            PaperEdge.paper(family, depth: depth).nsColor.setFill()
            Self.path(PaperEdge.outline(of: sheet, edge: edge), closed: true).fill()
            // The hairline on the three sides that show, just inside them.
            let line = sheet.insetBy(dx: CGFloat(SheetEdge.inset), dy: CGFloat(SheetEdge.inset))
            let edgeLine = Self.path(PaperEdge.outline(of: line, edge: edge,
                                                       radius: PaperEdge.radius - CGFloat(SheetEdge.inset)), closed: false)
            edgeLine.lineWidth = CGFloat(SheetEdge.width)
            Look.edgeInk.setStroke()
            edgeLine.stroke()
        }
        drawLabel(in: PaperEdge.sheet(at: 0, in: rail, edge: edge))
    }

    /// A sheet's outline from `PaperEdge.outline`: closed to fill it, open
    /// (the edge side left out) to stroke its hairline.
    private static func path(_ corners: [(point: CGPoint, radius: CGFloat)], closed: Bool) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: corners[0].point)
        for i in 1..<corners.count {
            let next = corners[(i + 1) % corners.count].point
            if corners[i].radius > 0, i < corners.count - 1 {
                path.appendArc(from: corners[i].point, to: next, radius: corners[i].radius)
            } else {
                path.line(to: corners[i].point)
            }
        }
        if closed { path.close() }
        return path
    }

    private var titleAttrs: [NSAttributedString.Key: Any] {
        [.font: Self.titleFont, .foregroundColor: family.titleInk.nsColor]
    }

    private var countAttrs: [NSAttributedString.Key: Any] {
        [.font: Self.countFont, .foregroundColor: family.titleInk.nsColor.withAlphaComponent(CGFloat(PaperEdge.countOpacity))]
    }

    /// Title (and sheet count) centred along the sheet — a row on top and
    /// bottom strips, an upright column on side strips — cut short with "…"
    /// when the strip is too short for it.
    private func drawLabel(in rect: NSRect) {
        let count = sheetCount > 1 ? "\(sheetCount)" : ""
        let pad = PaperEdge.padding, gap = PaperEdge.countGap
        if edge.runsHorizontally {
            let countText = NSAttributedString(string: count, attributes: countAttrs)
            let countWidth = count.isEmpty ? 0 : ceil(countText.size().width)
            let available = max(0, rect.width - pad * 2 - (count.isEmpty ? 0 : countWidth + gap))
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            var attrs = titleAttrs
            attrs[.paragraphStyle] = para
            let text = NSAttributedString(string: name, attributes: attrs)
            let size = text.size()
            let w = min(ceil(size.width), available)
            let total = w + (count.isEmpty ? 0 : gap + countWidth)
            let x = rect.midX - total / 2
            let y = rect.midY - size.height / 2
            text.draw(with: NSRect(x: x, y: y, width: w, height: size.height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            if !count.isEmpty {
                let cs = countText.size()
                countText.draw(at: NSPoint(x: x + w + gap, y: rect.midY - cs.height / 2))
            }
        } else {
            // The count stands upright under the title, not turned sideways.
            let countText = NSAttributedString(string: count, attributes: countAttrs)
            let countLength = count.isEmpty ? 0 : Self.uprightCountLength
            let available = max(0, rect.height - pad * 2 - (count.isEmpty ? 0 : countLength + gap))
            let nameLength = min(VerticalText.columnLength(name, titleAttrs), available)
            var top = rect.midY + (nameLength + (count.isEmpty ? 0 : gap + countLength)) / 2
            VerticalText.draw(name, attributes: titleAttrs,
                              centeredIn: NSRect(x: rect.minX, y: top - nameLength, width: rect.width, height: nameLength))
            top -= nameLength + gap
            if !count.isEmpty {
                let cs = countText.size()
                countText.draw(at: NSPoint(x: rect.midX - cs.width / 2, y: top - countLength / 2 - cs.height / 2))
            }
        }
    }

    /// How long the strip should be to hold its label (`PaperEdge.length`).
    static func preferredLength(title: String, count: Int, edge: DockEdge) -> CGFloat {
        let name = title.isEmpty ? "便签" : title
        let attrs: [NSAttributedString.Key: Any] = [.font: titleFont]
        let countAttrs: [NSAttributedString.Key: Any] = [.font: countFont]
        let number = "\(count)"
        if edge.runsHorizontally {
            return PaperEdge.length(title: ceil(NSAttributedString(string: name, attributes: attrs).size().width),
                                    count: count > 1 ? ceil(NSAttributedString(string: number, attributes: countAttrs).size().width) : nil)
        }
        return PaperEdge.length(title: VerticalText.columnLength(name, attrs),
                                count: count > 1 ? uprightCountLength : nil)
    }

    /// How much of a side strip the upright count takes: one line.
    private static var uprightCountLength: CGFloat { countFont.pointSize + 1 }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        controller?.expandFromDock()
    }

    override func mouseDown(with event: NSEvent) {
        controller?.expandFromDock(makeKey: true)
    }
}
