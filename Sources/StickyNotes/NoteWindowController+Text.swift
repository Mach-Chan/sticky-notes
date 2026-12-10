import AppKit
import StickyNotesCore

// Rich-text styling and checklists. Every change to existing text goes
// through `shouldChangeText`/`didChangeText`, so it can be undone (⌘Z) and
// is autosaved like typing. With no selection, styles apply to what is
// typed next.
extension NoteWindowController {

    /// Applies an attribute-only change to `range` as one undo step.
    private func editAttributes(in range: NSRange, actionName: String,
                                _ body: (NSTextStorage) -> Void) {
        guard let storage = textView.textStorage else { return }
        textView.breakUndoCoalescing()
        defer { textView.breakUndoCoalescing() }
        guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        body(storage)
        storage.endEditing()
        textView.didChangeText()
        textView.undoManager?.setActionName(actionName)
    }

    /// Applies a font change. In a look that shows its own type, the change
    /// is made to the stored font the shown one stands for, so it is kept.
    private func applyFontChange(actionName: String, _ transform: (NSFont) -> NSFont) {
        let range = textView.selectedRange()
        let s = textView.string as NSString
        let titleEnd = NSMaxRange(s.paragraphRange(for: NSRange(location: 0, length: 0)))
        if range.length == 0 {
            let typing = textView.typingAttributes
            let next = display.changedFont(shown: (typing[.font] as? NSFont) ?? defaultFont,
                                           stored: typing[.storedFont] as? NSFont,
                                           title: range.location < titleEnd, transform)
            textView.typingAttributes[.font] = next.shown
            textView.typingAttributes[.storedFont] = next.stored
            return
        }
        editAttributes(in: range, actionName: actionName) { storage in
            storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
                let next = display.changedFont(shown: (attrs[.font] as? NSFont) ?? defaultFont,
                                               stored: attrs[.storedFont] as? NSFont,
                                               title: subRange.location < titleEnd, transform)
                storage.addAttribute(.font, value: next.shown, range: subRange)
                if let stored = next.stored { storage.addAttribute(.storedFont, value: stored, range: subRange) }
            }
        }
    }

    private func toggleTrait(_ trait: NSFontTraitMask, actionName: String) {
        let fm = NSFontManager.shared
        // Toggle based on the first character, so a mixed selection becomes
        // uniformly bold (or italic) first, like other editors.
        // Judged on the stored font: a look may show titles heavier.
        let range = textView.selectedRange()
        var turnOn = true
        if range.length > 0, let storage = textView.textStorage {
            let attrs = storage.attributes(at: range.location, effectiveRange: nil)
            if let font = (attrs[.storedFont] ?? attrs[.font]) as? NSFont {
                turnOn = !fm.traits(of: font).contains(trait)
            }
        } else if let font = (textView.typingAttributes[.storedFont] ?? textView.typingAttributes[.font]) as? NSFont {
            turnOn = !fm.traits(of: font).contains(trait)
        }
        applyFontChange(actionName: actionName) { font in
            turnOn ? fm.convert(font, toHaveTrait: trait) : fm.convert(font, toNotHaveTrait: trait)
        }
    }

    @objc func toggleBoldAction() { toggleTrait(.boldFontMask, actionName: "加粗") }
    @objc func toggleItalicAction() { toggleTrait(.italicFontMask, actionName: "斜体") }

    @objc func toggleUnderlineAction() {
        let range = textView.selectedRange()
        if range.length == 0 {
            let cur = (textView.typingAttributes[.underlineStyle] as? Int) ?? 0
            textView.typingAttributes[.underlineStyle] =
                cur == 0 ? NSUnderlineStyle.single.rawValue : 0
            return
        }
        guard let storage = textView.textStorage else { return }
        var allUnderlined = true
        storage.enumerateAttribute(.underlineStyle, in: range, options: []) { value, _, stop in
            if ((value as? Int) ?? 0) == 0 { allUnderlined = false; stop.pointee = true }
        }
        editAttributes(in: range, actionName: "下划线") { storage in
            if allUnderlined {
                storage.removeAttribute(.underlineStyle, range: range)
            } else {
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }
    }

    @objc func increaseFontSizeAction() { changeFontSize(by: 2) }
    @objc func decreaseFontSizeAction() { changeFontSize(by: -2) }

    private func changeFontSize(by delta: CGFloat) {
        applyFontChange(actionName: delta > 0 ? "增大字号" : "减小字号") { font in
            NSFontManager.shared.convert(font, toSize: max(6, min(200, font.pointSize + delta)))
        }
    }

    // MARK: - Text color

    /// A chosen ink is stored as chosen and shown as the note shows that
    /// ink (the default ink near-black, or the note's colour in the title).
    func applyTextColor(_ color: NSColor) {
        let range = textView.selectedRange()
        let titleEnd = NSMaxRange((textView.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
        func ink(title: Bool) -> [NSAttributedString.Key: Any] {
            let shown = display.displayColor(for: color, title: title) ?? color
            return [.foregroundColor: shown, .storedColor: color, .shownColor: shown]
        }
        if range.length == 0 {
            for (key, value) in ink(title: range.location < titleEnd) { textView.typingAttributes[key] = value }
        } else {
            editAttributes(in: range, actionName: "文字颜色") { storage in
                let title = NSIntersectionRange(range, NSRange(location: 0, length: titleEnd))
                let body = NSIntersectionRange(range, NSRange(location: titleEnd, length: max(0, storage.length - titleEnd)))
                if title.length > 0 { storage.addAttributes(ink(title: true), range: title) }
                if body.length > 0 { storage.addAttributes(ink(title: false), range: body) }
            }
        }
        updateInkButton()
    }

    /// The ink dot shows the color at the caret (or selection start).
    func updateInkButton() {
        guard let textView, let inkButton else { return }
        let range = textView.selectedRange()
        var color = textView.typingAttributes[.foregroundColor] as? NSColor
        if range.length > 0, let storage = textView.textStorage, range.location < storage.length {
            color = storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
        }
        inkButton.color = color ?? display.ink
    }

    @objc func showInkMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let current = inkButton.color
        for (i, ink) in Palette.inkPresets.enumerated() {
            let shown = display.displayColor(for: ink.color, title: false) ?? ink.color
            let item = NSMenuItem(title: ink.name, action: #selector(inkMenuPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.image = Self.dotImage(shown)
            item.state = shown.isClose(to: current) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let more = NSMenuItem(title: "更多颜色…", action: #selector(showColorPanel(_:)), keyEquivalent: "")
        more.target = self
        menu.addItem(more)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    @objc private func inkMenuPicked(_ sender: NSMenuItem) {
        guard Palette.inkPresets.indices.contains(sender.tag) else { return }
        applyTextColor(Palette.inkPresets[sender.tag].color)
    }

    @objc func showColorPanel(_ sender: Any?) {
        // The text view handles the panel's changeColor: itself (with undo).
        window?.makeFirstResponder(textView)
        let panel = NSColorPanel.shared
        panel.color = inkButton.color
        panel.orderFront(nil)
    }

    static func dotImage(_ color: NSColor, diameter: CGFloat = 12) -> NSImage {
        NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            NSColor.black.withAlphaComponent(0.18).setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 0.5
            ring.stroke()
            return true
        }
    }

    // MARK: - Checklist

    /// ⌘↩: tick or untick the item the caret is in.
    @objc func toggleItemAction() {
        let s = textView.string as NSString
        var index = textView.selectedRange().location
        // At the very end the caret belongs to the last line, unless that
        // line is a fresh empty one.
        if index == s.length, index > 0, s.character(at: index - 1) != 0x0A { index -= 1 }
        guard index < s.length, textView.toggleCheckbox(at: index) else {
            NSSound.beep()
            return
        }
    }

    /// Deletes every ticked item in this note (one undo step).
    @objc func clearCheckedAction() {
        guard let storage = textView.textStorage else { return }
        let edits = Checklist.removeCheckedEdits(in: storage)
        let selection = textView.selectedRange()
        guard textView.apply(edits, actionName: "清除已勾选") else { return }
        let length = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: min(Checklist.mapSelection(selection, through: edits).location, length), length: 0))
    }

    var hasCheckedItems: Bool {
        textView.string.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("\u{2611}") }
    }

    @objc func toggleChecklistAction() {
        guard let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let edits = Checklist.listToggleEdits(in: storage, selection: selection, style: textView.checklistStyle)
        guard textView.apply(edits, actionName: "清单") else { return }
        textView.setSelectedRange(Checklist.mapSelection(selection, through: edits))
        textView.typingAttributes[.strikethroughStyle] = nil
    }
}

extension NoteWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(clearCheckedAction) { return hasCheckedItems }
        if menuItem.action == #selector(spreadAction) { return coordinator?.canFanOut(self) ?? false }
        return true
    }
}
