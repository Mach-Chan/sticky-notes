import AppKit

/// Checklist lines start with `☐ ` (open) or `☑ ` (done). Done lines are
/// struck through and dimmed. Everything here is pure text logic; the text
/// view applies the returned edits so each one is a single undo step.
public enum Checklist {
    public static let uncheckedChar: unichar = 0x2610   // ☐
    public static let checkedChar: unichar = 0x2611     // ☑
    public static let uncheckedPrefix = "\u{2610} "

    public static func isBox(_ ch: unichar) -> Bool {
        ch == uncheckedChar || ch == checkedChar
    }

    /// Colors and font a checklist edit should use.
    public struct Style {
        public var textColor: NSColor
        public var checkedColor: NSColor
        public var font: NSFont

        public init(textColor: NSColor, checkedColor: NSColor, font: NSFont) {
            self.textColor = textColor; self.checkedColor = checkedColor; self.font = font
        }
    }

    /// A replacement of `range` (in the original text) by `replacement`.
    public struct Edit {
        public let range: NSRange
        public let replacement: NSAttributedString
    }

    // MARK: - Lines

    /// Content ranges (line terminators excluded) of every line `selection`
    /// touches. Always returns at least one (possibly empty) range.
    public static func lineContentRanges(in s: NSString, selection: NSRange) -> [NSRange] {
        let clamped = NSRange(location: min(selection.location, s.length),
                              length: min(selection.length, s.length - min(selection.location, s.length)))
        let lines = s.lineRange(for: clamped)
        var ranges: [NSRange] = []
        s.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { _, r, _, _ in
            ranges.append(r)
        }
        if ranges.isEmpty { ranges = [NSRange(location: lines.location, length: 0)] }
        return ranges
    }

    /// The content range (terminator excluded) of the line containing `index`.
    public static func lineContentRange(in s: NSString, at index: Int) -> NSRange {
        guard s.length > 0 else { return NSRange(location: 0, length: 0) }
        var start = 0, contentsEnd = 0, end = 0
        s.getLineStart(&start, end: &end, contentsEnd: &contentsEnd,
                       for: NSRange(location: min(index, s.length), length: 0))
        return NSRange(location: start, length: contentsEnd - start)
    }

    static func isChecklistLine(_ s: NSString, _ r: NSRange) -> Bool {
        r.length >= 1 && isBox(s.character(at: r.location))
    }

    /// Length of the `☐ ` / `☑ ` marker at the start of a checklist line.
    static func markerLength(_ s: NSString, _ r: NSRange) -> Int {
        guard isChecklistLine(s, r) else { return 0 }
        return r.length >= 2 && s.character(at: r.location + 1) == 0x20 ? 2 : 1
    }

    // MARK: - Toggling one box

    /// The edit that checks / unchecks the checklist line containing `index`,
    /// or nil when that line is not a checklist line.
    public static func toggleEdit(in text: NSAttributedString, lineAt index: Int, style: Style) -> Edit? {
        let s = text.string as NSString
        let r = lineContentRange(in: s, at: index)
        guard isChecklistLine(s, r) else { return nil }
        let line = NSMutableAttributedString(attributedString: text.attributedSubstring(from: r))
        let wasChecked = s.character(at: r.location) == checkedChar
        line.replaceCharacters(in: NSRange(location: 0, length: 1),
                               with: wasChecked ? "\u{2610}" : "\u{2611}")
        let marker = markerLength(s, r)
        let rest = NSRange(location: marker, length: line.length - marker)
        if rest.length > 0 {
            if wasChecked {
                line.removeAttribute(.strikethroughStyle, range: rest)
                line.addAttribute(.foregroundColor, value: style.textColor, range: rest)
            } else {
                line.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
                line.addAttribute(.foregroundColor, value: style.checkedColor, range: rest)
            }
        }
        return Edit(range: r, replacement: line)
    }

    // MARK: - Turning lines into a list and back

    /// Edits (in descending order, apply as given) that make every selected
    /// line a checklist line — or, when all of them already are, plain lines.
    public static func listToggleEdits(in text: NSAttributedString, selection: NSRange, style: Style) -> [Edit] {
        let s = text.string as NSString
        let ranges = lineContentRanges(in: s, selection: selection)
        let allChecklist = ranges.allSatisfy { isChecklistLine(s, $0) }
        var edits: [Edit] = []
        for r in ranges.reversed() {
            if allChecklist {
                // Two edits per line: restyle the text after the marker
                // (same length), then drop the marker itself.
                let marker = markerLength(s, r)
                let restRange = NSRange(location: r.location + marker, length: r.length - marker)
                if restRange.length > 0 {
                    let rest = NSMutableAttributedString(attributedString: text.attributedSubstring(from: restRange))
                    let whole = NSRange(location: 0, length: rest.length)
                    rest.removeAttribute(.strikethroughStyle, range: whole)
                    // Undo the "done" dimming, but keep any ink the user chose.
                    rest.enumerateAttribute(.foregroundColor, in: whole) { value, sub, _ in
                        if let c = value as? NSColor, sameColor(c, style.checkedColor) {
                            rest.addAttribute(.foregroundColor, value: style.textColor, range: sub)
                        }
                    }
                    edits.append(Edit(range: restRange, replacement: rest))
                }
                edits.append(Edit(range: NSRange(location: r.location, length: marker),
                                  replacement: NSAttributedString()))
            } else if !isChecklistLine(s, r) {
                var font = style.font
                if r.length > 0, let f = text.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont {
                    font = f
                }
                let prefix = NSAttributedString(string: uncheckedPrefix,
                                                attributes: [.font: font, .foregroundColor: style.textColor])
                edits.append(Edit(range: NSRange(location: r.location, length: 0), replacement: prefix))
            }
        }
        return edits
    }

    /// Where `selection` ends up after applying `edits` (descending order):
    /// the caret stays with the text it was next to, and a box inserted at
    /// the caret goes before it.
    public static func mapSelection(_ selection: NSRange, through edits: [Edit]) -> NSRange {
        var start = selection.location
        var end = selection.location + selection.length
        for e in edits {
            let a = e.range.location, b = e.range.location + e.range.length
            let n = e.replacement.length
            func map(_ p: Int) -> Int {
                if p < a || (p == a && e.range.length > 0) { return p }
                if p >= b { return p + n - (b - a) }
                return a + min(p - a, n)
            }
            start = map(start)
            end = map(end)
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    // MARK: - Clearing done items

    /// Edits (descending order) that delete every checked line, including
    /// its line break.
    public static func removeCheckedEdits(in text: NSAttributedString) -> [Edit] {
        let s = text.string as NSString
        var edits: [Edit] = []
        s.enumerateSubstrings(in: NSRange(location: 0, length: s.length),
                              options: [.byLines, .substringNotRequired]) { _, content, enclosing, _ in
            guard content.length > 0, s.character(at: content.location) == checkedChar else { return }
            var range = enclosing
            // The last line has no break of its own: take the one before it.
            if NSMaxRange(enclosing) == s.length, NSMaxRange(content) == s.length, content.location > 0 {
                range = NSRange(location: content.location - 1, length: content.length + 1)
            }
            edits.append(Edit(range: range, replacement: NSAttributedString()))
        }
        return edits.reversed()
    }

    // MARK: - Summary

    /// The first non-empty line, without a checkbox: what the note is about.
    public static func title(of text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            var t = line.trimmingCharacters(in: .whitespaces)
            if let first = t.unicodeScalars.first, first == "\u{2610}" || first == "\u{2611}" {
                t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if !t.isEmpty { return t }
        }
        return ""
    }

    /// Number of open (unchecked) items.
    public static func openCount(in text: String) -> Int {
        text.split(whereSeparator: \.isNewline)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\u{2610}") }.count
    }

    // MARK: - Paragraph layout

    /// Space under the title line, for a title shown in `font`: about
    /// twice the space between items, so the title stands apart.
    public static func titleGap(for font: NSFont) -> CGFloat {
        round(font.pointSize * 0.6)
    }

    /// Wrapped lines of an item line up after its box, and items get a
    /// little air between them, so each one reads as one item. With
    /// `titleGap`, a title followed by more text gets `titleGap(for:)` below
    /// it: on screen only, stored text keeps item spacing alone.
    public static func normalizeParagraphs(in text: NSMutableAttributedString, range: NSRange? = nil,
                                           titleGap showsTitleGap: Bool = false) {
        let s = text.string as NSString
        guard s.length > 0 else { return }
        let target = s.paragraphRange(for: range ?? NSRange(location: 0, length: s.length))
        s.enumerateSubstrings(in: target, options: [.byParagraphs, .substringNotRequired]) { _, content, enclosing, _ in
            let at = enclosing.location
            let current = (text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)
                ?? .default
            var indent: CGFloat = 0, spacing: CGFloat = 0
            let font = (text.attribute(.font, at: at, effectiveRange: nil) as? NSFont)
                ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            if isChecklistLine(s, content) {
                // The wider of both boxes, so ticking never shifts the text.
                indent = ["\u{2610} ", "\u{2611} "].map {
                    ceil(NSAttributedString(string: $0, attributes: [.font: font]).size().width)
                }.max()!
                spacing = round(font.pointSize * 0.3)
            }
            if showsTitleGap, at == 0, NSMaxRange(enclosing) < s.length {
                spacing = max(spacing, titleGap(for: font))
            }
            guard current.headIndent != indent || current.paragraphSpacing != spacing
                    || current.firstLineHeadIndent != 0 else { return }
            let style = (current.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            style.headIndent = indent
            style.firstLineHeadIndent = 0
            style.paragraphSpacing = spacing
            text.addAttribute(.paragraphStyle, value: style.copy(), range: enclosing)
        }
    }

    /// Rich text for plain `text`: the first line styled like a title, the
    /// rest like body text, checked items struck through and dimmed.
    public static func attributedText(fromPlain text: String,
                                      title: [NSAttributedString.Key: Any],
                                      body: [NSAttributedString.Key: Any],
                                      style: Style, titleGap: Bool = false) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let piece = NSMutableAttributedString(string: line + (i < lines.count - 1 ? "\n" : ""),
                                                  attributes: i == 0 ? title : body)
            let ns = line as NSString
            if ns.length > 0, ns.character(at: 0) == checkedChar {
                let marker = markerLength(ns, NSRange(location: 0, length: ns.length))
                let rest = NSRange(location: marker, length: ns.length - marker)
                if rest.length > 0 {
                    piece.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
                    piece.addAttribute(.foregroundColor, value: style.checkedColor, range: rest)
                }
            }
            result.append(piece)
        }
        normalizeParagraphs(in: result, titleGap: titleGap)
        return result
    }

    // MARK: - Return key

    public enum NewlineAction: Equatable {
        /// Not in a checklist line: insert a normal newline.
        case normal
        /// Empty checklist line: remove its marker (exits the list).
        case exitList(removing: NSRange)
        /// Non-empty checklist line: newline plus a fresh open box.
        case continueList
    }

    public static func newlineAction(in s: NSString, selection: NSRange) -> NewlineAction {
        guard selection.length == 0, s.length > 0 else { return .normal }
        let r = lineContentRange(in: s, at: selection.location)
        guard isChecklistLine(s, r) else { return .normal }
        let marker = markerLength(s, r)
        let rest = s.substring(with: NSRange(location: r.location + marker, length: r.length - marker))
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            return .exitList(removing: NSRange(location: r.location, length: marker))
        }
        return .continueList
    }

    /// Whether a click at character `index` lands on the box of its line.
    public static func isBoxHit(in s: NSString, index: Int) -> Bool {
        guard s.length > 0 else { return false }
        let r = lineContentRange(in: s, at: min(index, s.length - 1))
        return isChecklistLine(s, r) && index <= r.location + 1
    }

    // MARK: - Markdown (daily digest)

    public enum MarkdownLine: Equatable {
        case done(String)
        case todo(String)
        case plain
    }

    public static func markdownLine(_ line: String) -> MarkdownLine {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\u{2611}") {
            return .done(t.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        if t.hasPrefix("\u{2610}") {
            return .todo(t.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        return .plain
    }

    /// Same color, also when rich text brought it back as the same
    /// components in another RGB space.
    static func sameColor(_ a: NSColor, _ b: NSColor) -> Bool {
        let e: CGFloat = 0.004
        func near(_ x: NSColor, _ y: NSColor) -> Bool {
            abs(x.redComponent - y.redComponent) < e && abs(x.greenComponent - y.greenComponent) < e
                && abs(x.blueComponent - y.blueComponent) < e && abs(x.alphaComponent - y.alphaComponent) < e
        }
        if let x = a.usingType(.componentBased), let y = b.usingType(.componentBased),
           x.colorSpace.colorSpaceModel == .rgb, y.colorSpace.colorSpaceModel == .rgb, near(x, y) {
            return true
        }
        guard let x = a.usingColorSpace(.sRGB), let y = b.usingColorSpace(.sRGB) else { return a == b }
        return near(x, y)
    }
}
