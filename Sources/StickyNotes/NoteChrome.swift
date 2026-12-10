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
/// shutter door; what remains is a capsule a few points off the edge with
/// the note's colour dot, the top sheet's title and the stack's size.
/// Hovering rolls it back out.
final class ShutterView: NSView {
    weak var controller: NoteWindowController?
    var image: NSImage? { didSet { needsDisplay = true } }
    var edge: DockEdge = .top { didSet { needsDisplay = true } }
    var accent: NSColor = .systemBlue { didSet { needsDisplay = true } }
    /// The full (docked) frame of the note, in screen coordinates: the
    /// snapshot keeps its place along the edge while the strip shrinks.
    var fullFrame: NSRect = .zero
    /// What the strip holds: the top sheet's title and how many sheets.
    var title = "" { didSet { needsDisplay = true } }
    var sheetCount = 1 { didSet { needsDisplay = true } }

    private var thickness: CGFloat { Look.stripThickness }
    /// Air between the screen edge and the capsule.
    static let gap: CGFloat = 4
    static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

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
        // up, only the capsule shows.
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
        drawCapsule()
    }

    private var name: String { title.isEmpty ? "便签" : title }

    /// A pill a few points off the edge: colour dot, title, sheet count.
    private func drawCapsule() {
        var pill = railRect
        let gap = Self.gap
        switch edge {
        case .top: pill.size.height -= gap
        case .bottom: pill.origin.y += gap; pill.size.height -= gap
        case .left: pill.origin.x += gap; pill.size.width -= gap
        case .right: pill.size.width -= gap
        }
        pill = pill.insetBy(dx: 1, dy: 1)
        guard pill.width > 2, pill.height > 2 else { return }
        let r = min(pill.width, pill.height) / 2
        let path = NSBezierPath(roundedRect: pill, xRadius: r, yRadius: r)
        NSColor(white: 0.985, alpha: 0.97).setFill()
        path.fill()
        let edge = NSBezierPath(roundedRect: pill.insetBy(dx: CGFloat(SheetEdge.inset), dy: CGFloat(SheetEdge.inset)),
                                xRadius: r - CGFloat(SheetEdge.inset), yRadius: r - CGFloat(SheetEdge.inset))
        edge.lineWidth = CGFloat(SheetEdge.width)
        Look.edgeInk.setStroke()
        edge.stroke()
        drawLabel(in: pill,
                  attrs: [.font: Self.titleFont, .foregroundColor: Look.ink],
                  countAttrs: [.font: Self.countFont, .foregroundColor: Look.iconTint],
                  dot: accent, inset: 11)
    }

    /// Title (and sheet count) centred along the strip — a row on top and
    /// bottom strips, an upright column on side strips — after a colour dot.
    private func drawLabel(in rect: NSRect, attrs: [NSAttributedString.Key: Any],
                           countAttrs: [NSAttributedString.Key: Any], dot: NSColor, inset: CGFloat) {
        let count = sheetCount > 1 ? "\(sheetCount)张" : ""
        let dotSide: CGFloat = 6, dotGap: CGFloat = 6
        let lead = dotSide + dotGap
        if edge.runsHorizontally {
            let text = NSMutableAttributedString(string: name, attributes: attrs)
            if !count.isEmpty { text.append(NSAttributedString(string: " · \(sheetCount) 张", attributes: countAttrs)) }
            let available = rect.width - inset * 2 - lead
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            text.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: text.length))
            let size = text.size()
            let w = min(size.width, available)
            let x = rect.midX - (w + lead) / 2
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: rect.midY - dotSide / 2, width: dotSide, height: dotSide)).fill()
            text.draw(with: NSRect(x: x + lead, y: rect.midY - size.height / 2 + 1, width: w + 1, height: size.height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            let countLength = count.isEmpty ? 0 : VerticalText.columnLength(count, countAttrs) + 4
            let available = rect.height - inset * 2 - lead - countLength
            let nameLength = min(VerticalText.columnLength(name, attrs), available)
            var top = rect.midY + (lead + nameLength + countLength) / 2
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - dotSide / 2, y: top - dotSide, width: dotSide, height: dotSide)).fill()
            top -= lead
            VerticalText.draw(name, attributes: attrs,
                              centeredIn: NSRect(x: rect.minX, y: top - nameLength, width: rect.width, height: nameLength))
            top -= nameLength + 4
            if !count.isEmpty {
                let len = countLength - 4
                VerticalText.draw(count, attributes: countAttrs,
                                  centeredIn: NSRect(x: rect.minX, y: top - len, width: rect.width, height: len))
            }
        }
    }

    /// How long the capsule should be to hold its label.
    static func preferredLength(title: String, count: Int, edge: DockEdge) -> CGFloat {
        let name = title.isEmpty ? "便签" : title
        let attrs: [NSAttributedString.Key: Any] = [.font: titleFont]
        let countAttrs: [NSAttributedString.Key: Any] = [.font: countFont]
        let length: CGFloat
        if edge.runsHorizontally {
            length = NSAttributedString(string: name, attributes: attrs).size().width
                + (count > 1 ? NSAttributedString(string: " · \(count) 张", attributes: countAttrs).size().width : 0)
        } else {
            length = VerticalText.columnLength(name, attrs)
                + (count > 1 ? VerticalText.columnLength("\(count)张", countAttrs) + 4 : 0)
        }
        return max(72, ceil(length + 44))
    }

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
