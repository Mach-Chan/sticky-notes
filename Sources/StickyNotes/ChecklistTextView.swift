import AppKit
import StickyNotesCore

/// NSTextView that understands checklist lines beginning with "☐ " / "☑ ".
/// - Clicking the box glyph toggles it; checked lines get strikethrough + dim color.
/// - Pressing Return inside a checklist line continues the list; Return on an
///   empty checklist line exits the list.
/// - Pressing in the blank area below the text drags just this sheet.
/// Every change goes through `shouldChangeText`/`didChangeText`, so it is
/// undoable and autosaved like typing.
final class ChecklistTextView: NSTextView {
    var fade: TextFade?

    /// A short label at the end of the first line (the open-item count);
    /// the first line wraps before it.
    var cornerLabel: NSAttributedString? {
        didSet { updateCornerExclusion(); needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let drawAll = {
            super.draw(dirtyRect)
            self.drawCornerLabel()
        }
        if let fade { fade.draw(in: self, dirtyRect, drawAll) } else { drawAll() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateCornerExclusion()
    }

    private var cornerLabelWidth: CGFloat { cornerLabel.map { ceil($0.size().width) } ?? 0 }
    private var cornerExclusion: NSRect = .zero

    /// Keeps the first line's text clear of the corner label. Only set when
    /// it moves: setting it lays the text out again.
    private func updateCornerExclusion() {
        guard let container = textContainer else { return }
        let w = cornerLabelWidth
        let rect = w > 0 ? NSRect(x: container.size.width - w - 8, y: 0, width: w + 8, height: 12) : .zero
        guard rect != cornerExclusion else { return }
        cornerExclusion = rect
        container.exclusionPaths = rect.isEmpty ? [] : [NSBezierPath(rect: rect)]
    }

    /// Drawn on the first line's baseline, flush with the right margin.
    private func drawCornerLabel() {
        guard let label = cornerLabel, label.length > 0, let lm = layoutManager,
              let container = textContainer, lm.numberOfGlyphs > 0 else { return }
        let line = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let baseline = textContainerOrigin.y + line.minY + lm.location(forGlyphAt: 0).y
        let font = (label.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 12)
        let x = textContainerOrigin.x + container.size.width - cornerLabelWidth
        label.draw(at: NSPoint(x: x, y: baseline - font.ascender))
    }

    var defaultTextColor: NSColor = Palette.defaultText
    var checkedTextColor: NSColor = Palette.checkedText

    var checklistStyle: Checklist.Style {
        Checklist.Style(textColor: defaultTextColor, checkedColor: checkedTextColor,
                        font: (typingAttributes[.font] as? NSFont) ?? font ?? NSFont.systemFont(ofSize: 15))
    }

    // MARK: - Click to toggle

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        // Clicking blank space below the text drags just this sheet.
        if let lm = layoutManager, let tc = textContainer {
            let used = lm.usedRect(for: tc)
            if point.y > used.maxY + textContainerInset.height + 6 {
                window?.performDrag(with: event)
                return
            }
        }

        let index = characterIndexForInsertion(at: point)
        if Checklist.isBoxHit(in: string as NSString, index: index),
           toggleCheckbox(at: min(index, max(0, (string as NSString).length - 1))) {
            return
        }
        super.mouseDown(with: event)
    }

    /// Checks / unchecks the checklist line containing `index`.
    @discardableResult
    func toggleCheckbox(at index: Int) -> Bool {
        guard let storage = textStorage,
              let edit = Checklist.toggleEdit(in: storage, lineAt: index, style: checklistStyle) else { return false }
        let selection = selectedRanges
        guard apply([edit], actionName: "勾选") else { return false }
        selectedRanges = selection
        return true
    }

    /// Applies edits (descending order) as one undo step. Returns false when
    /// the text view refused the change.
    @discardableResult
    func apply(_ edits: [Checklist.Edit], actionName: String) -> Bool {
        guard let storage = textStorage, !edits.isEmpty else { return false }
        // Keep this a step of its own, separate from typing around it.
        breakUndoCoalescing()
        defer { breakUndoCoalescing() }
        var applied = false
        for e in edits {
            guard shouldChangeText(in: e.range, replacementString: e.replacement.string) else { continue }
            storage.replaceCharacters(in: e.range, with: e.replacement)
            didChangeText()
            applied = true
        }
        if applied { undoManager?.setActionName(actionName) }
        return applied
    }

    // MARK: - Continue / exit the list on Return

    override func insertNewline(_ sender: Any?) {
        switch Checklist.newlineAction(in: string as NSString, selection: selectedRange()) {
        case .normal:
            super.insertNewline(sender)
        case .exitList(let marker):
            // Empty checklist line → remove the box and exit the list.
            breakUndoCoalescing()
            if shouldChangeText(in: marker, replacementString: "") {
                textStorage?.replaceCharacters(in: marker, with: "")
                didChangeText()
            }
        case .continueList:
            // Continue with a fresh, un-struck box. Keep the user's ink;
            // only drop the dimmed "checked" color.
            super.insertNewline(sender)
            var attrs = typingAttributes
            attrs[.strikethroughStyle] = nil
            if let c = attrs[.foregroundColor] as? NSColor, c.isClose(to: checkedTextColor) {
                attrs[.foregroundColor] = defaultTextColor
            }
            typingAttributes = attrs
            insertText(Checklist.uncheckedPrefix, replacementRange: selectedRange())
        }
    }
}

/// Text running past the bottom of the visible area fades out instead of
/// being cut through a line. Drawn by the text view itself (a transparency
/// group), so it also holds for snapshots.
final class TextFade: NSObject {
    let height: CGFloat
    private weak var textView: NSTextView?
    private var lastRect: NSRect = .zero

    init(height: CGFloat, textView: NSTextView, scroll: NSScrollView) {
        self.height = height
        self.textView = textView
        super.init()
        scroll.automaticallyAdjustsContentInsets = false
        // Room to scroll the last line clear of the fade.
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: height * 0.7, right: 0)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }

    /// The faded band, in text view coordinates (flipped: bottom = maxY).
    var rect: NSRect {
        guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return .zero }
        let visible = tv.convert(clip.bounds, from: clip)
        return NSRect(x: visible.minX, y: visible.maxY - height, width: visible.width, height: height)
    }

    @objc private func scrolled() {
        guard let tv = textView else { return }
        tv.setNeedsDisplay(lastRect)
        lastRect = rect
        tv.setNeedsDisplay(lastRect)
    }

    func draw(in tv: NSTextView, _ dirtyRect: NSRect, _ drawText: () -> Void) {
        let band = rect
        guard band.intersects(dirtyRect), let ctx = NSGraphicsContext.current?.cgContext else { drawText(); return }
        lastRect = band
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        drawText()
        ctx.setBlendMode(.destinationOut)
        // Flipped view: angle 90 runs from the top of the band to its bottom.
        NSGradient(starting: NSColor.black.withAlphaComponent(0), ending: .black)?.draw(in: band, angle: 90)
        ctx.endTransparencyLayer()
    }
}

extension ChecklistTextView {
    /// A font picked in the font panel is stored as picked.
    override func changeFont(_ sender: Any?) {
        super.changeFont(sender)
        guard let storage = textStorage else { return }
        for value in selectedRanges {
            let r = value.rangeValue
            if r.length > 0, NSMaxRange(r) <= storage.length { storage.removeAttribute(.storedFont, range: r) }
        }
        typingAttributes[.storedFont] = nil
    }
}

/// Draws the ☐ / ☑ that open a checklist line as a round checkbox (ticked:
/// filled with the note's colour). The characters themselves stay in the
/// text, so saving, clicking and the plain-text copy are unchanged.
final class ChecklistLayoutManager: NSLayoutManager {
    var stroke = Look.boxStroke
    var fill = NSColor(hex: 0x3B82F6)

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0 else {
            return super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        }
        let s = storage.string as NSString
        var runStart = glyphsToShow.location
        let end = NSMaxRange(glyphsToShow)
        for g in glyphsToShow.location..<end {
            let ci = characterIndexForGlyph(at: g)
            guard ci < s.length, Checklist.isBox(s.character(at: ci)),
                  ci == 0 || s.character(at: ci - 1) == 0x0A else { continue }
            if g > runStart { super.drawGlyphs(forGlyphRange: NSRange(location: runStart, length: g - runStart), at: origin) }
            drawBox(glyph: g, character: ci, checked: s.character(at: ci) == Checklist.checkedChar, origin: origin)
            runStart = g + 1
        }
        if runStart < end { super.drawGlyphs(forGlyphRange: NSRange(location: runStart, length: end - runStart), at: origin) }
    }

    private func drawBox(glyph g: Int, character ci: Int, checked: Bool, origin: NSPoint) {
        guard let storage = textStorage else { return }
        let font = (storage.attribute(.font, at: ci, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 14)
        let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let loc = location(forGlyphAt: g)
        let baseline = origin.y + line.minY + loc.y          // flipped: y grows downward
        let side = round(font.pointSize * 0.8)
        let midY = baseline - font.capHeight * 0.5
        // Flush with the text margin, leaving air before the item's text.
        let rect = NSRect(x: origin.x + line.minX + loc.x - 0.5, y: round(midY - side / 2), width: side, height: side)
        let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
        if checked {
            fill.setFill()
            path.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: rect.minX + side * 0.27, y: rect.minY + side * 0.52))
            tick.line(to: NSPoint(x: rect.minX + side * 0.44, y: rect.minY + side * 0.69))
            tick.line(to: NSPoint(x: rect.minX + side * 0.74, y: rect.minY + side * 0.33))
            tick.lineWidth = max(1.4, side * 0.12)
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        } else {
            stroke.setStroke()
            path.lineWidth = 1.25
            path.stroke()
        }
    }
}
