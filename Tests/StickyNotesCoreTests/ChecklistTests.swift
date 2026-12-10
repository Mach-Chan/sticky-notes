import AppKit
import Testing
@testable import StickyNotesCore

@Suite struct ChecklistTests {
    let ink = NSColor(srgbRed: 0.24, green: 0.21, blue: 0.17, alpha: 1)
    let dim = NSColor(srgbRed: 0.56, green: 0.53, blue: 0.46, alpha: 1)
    let blue = NSColor(srgbRed: 0.29, green: 0.42, blue: 0.54, alpha: 1)
    var style: Checklist.Style { .init(textColor: ink, checkedColor: dim, font: .systemFont(ofSize: 15)) }

    func apply(_ edits: [Checklist.Edit], to text: NSAttributedString) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        for e in edits { out.replaceCharacters(in: e.range, with: e.replacement) }
        return out
    }

    func plain(_ s: String, color: NSColor? = nil) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.foregroundColor: color ?? ink, .font: NSFont.systemFont(ofSize: 15)])
    }

    @Test func checkingStrikesAndDimsTheRestOfTheLine() throws {
        let text = plain("标题\n☐ 写周报\n下一行")
        let edit = try #require(Checklist.toggleEdit(in: text, lineAt: 4, style: style))
        let out = apply([edit], to: text)
        #expect(out.string == "标题\n☑ 写周报\n下一行")
        let rest = (out.string as NSString).range(of: "写周报")
        #expect(out.attribute(.strikethroughStyle, at: rest.location, effectiveRange: nil) as? Int
                == NSUnderlineStyle.single.rawValue)
        #expect(Checklist.sameColor(out.attribute(.foregroundColor, at: rest.location, effectiveRange: nil) as! NSColor, dim))
        // The next line is untouched.
        let next = (out.string as NSString).range(of: "下一行")
        #expect(out.attribute(.strikethroughStyle, at: next.location, effectiveRange: nil) == nil)
    }

    @Test func uncheckingRestoresTheLine() throws {
        let text = plain("☐ 写周报")
        let checked = apply([try #require(Checklist.toggleEdit(in: text, lineAt: 0, style: style))], to: text)
        let back = apply([try #require(Checklist.toggleEdit(in: checked, lineAt: 0, style: style))], to: checked)
        #expect(back.string == "☐ 写周报")
        #expect(back.attribute(.strikethroughStyle, at: 3, effectiveRange: nil) == nil)
        #expect(Checklist.sameColor(back.attribute(.foregroundColor, at: 3, effectiveRange: nil) as! NSColor, ink))
    }

    @Test func toggleIgnoresPlainLines() {
        #expect(Checklist.toggleEdit(in: plain("普通的一行"), lineAt: 0, style: style) == nil)
        #expect(Checklist.toggleEdit(in: plain(""), lineAt: 0, style: style) == nil)
    }

    @Test func boxWithoutSpaceStillTogglesWholeText() throws {
        let text = plain("☐abc")
        let out = apply([try #require(Checklist.toggleEdit(in: text, lineAt: 0, style: style))], to: text)
        #expect(out.string == "☑abc")
        #expect(out.attribute(.strikethroughStyle, at: 1, effectiveRange: nil) != nil)
    }

    @Test func listToggleAddsBoxesToEverySelectedLine() {
        let text = plain("一\n二\n\n三")
        let out = apply(Checklist.listToggleEdits(in: text, selection: NSRange(location: 0, length: 6), style: style), to: text)
        #expect(out.string == "☐ 一\n☐ 二\n☐ \n☐ 三")
    }

    @Test func listToggleOnlyAddsWhereMissing() {
        let text = plain("☐ 一\n二")
        let out = apply(Checklist.listToggleEdits(in: text, selection: NSRange(location: 0, length: 5), style: style), to: text)
        #expect(out.string == "☐ 一\n☐ 二")
    }

    @Test func listToggleRemovesBoxesKeepingChosenInk() {
        let text = NSMutableAttributedString(attributedString: plain("☐ 蓝色\n☑ 完成", color: ink))
        text.addAttribute(.foregroundColor, value: blue, range: NSRange(location: 2, length: 2))
        text.addAttributes([.foregroundColor: dim, .strikethroughStyle: 1], range: NSRange(location: 7, length: 2))
        let out = apply(Checklist.listToggleEdits(in: text, selection: NSRange(location: 0, length: text.length), style: style), to: text)
        #expect(out.string == "蓝色\n完成")
        #expect(Checklist.sameColor(out.attribute(.foregroundColor, at: 0, effectiveRange: nil) as! NSColor, blue))
        #expect(Checklist.sameColor(out.attribute(.foregroundColor, at: 3, effectiveRange: nil) as! NSColor, ink))
        #expect(out.attribute(.strikethroughStyle, at: 3, effectiveRange: nil) == nil)
    }

    @Test func listToggleOnEmptyText() {
        let out = apply(Checklist.listToggleEdits(in: plain(""), selection: NSRange(location: 0, length: 0), style: style), to: plain(""))
        #expect(out.string == "☐ ")
    }

    @Test func caretFollowsItsTextThroughListEdits() {
        let text = plain("一二\n三")
        let add = Checklist.listToggleEdits(in: text, selection: NSRange(location: 1, length: 0), style: style)
        #expect(Checklist.mapSelection(NSRange(location: 1, length: 0), through: add) == NSRange(location: 3, length: 0))
        #expect(Checklist.mapSelection(NSRange(location: 0, length: 0), through: add) == NSRange(location: 2, length: 0))
        let all = Checklist.listToggleEdits(in: text, selection: NSRange(location: 0, length: 4), style: style)
        #expect(Checklist.mapSelection(NSRange(location: 0, length: 4), through: all) == NSRange(location: 2, length: 6))

        let listed = plain("☐ 一二\n☐ 三")
        let remove = Checklist.listToggleEdits(in: listed, selection: NSRange(location: 3, length: 0), style: style)
        #expect(Checklist.mapSelection(NSRange(location: 3, length: 0), through: remove) == NSRange(location: 1, length: 0))
        // A caret inside the removed box lands where the box was.
        #expect(Checklist.mapSelection(NSRange(location: 1, length: 0), through: remove) == NSRange(location: 0, length: 0))
        let removeAll = Checklist.listToggleEdits(in: listed, selection: NSRange(location: 0, length: 8), style: style)
        #expect(apply(removeAll, to: listed).string == "一二\n三")
        #expect(Checklist.mapSelection(NSRange(location: 0, length: 8), through: removeAll) == NSRange(location: 0, length: 4))
    }

    @Test func returnKeyBehaviour() {
        func action(_ s: String, _ caret: Int) -> Checklist.NewlineAction {
            Checklist.newlineAction(in: s as NSString, selection: NSRange(location: caret, length: 0))
        }
        #expect(action("☐ 买菜", 4) == .continueList)
        #expect(action("☐ ", 2) == .exitList(removing: NSRange(location: 0, length: 2)))
        #expect(action("☐ 买菜\n☐ ", 7) == .exitList(removing: NSRange(location: 5, length: 2)))
        #expect(action("☐", 1) == .exitList(removing: NSRange(location: 0, length: 1)))
        #expect(action("普通", 2) == .normal)
        // The empty line after a checklist line is not part of the list.
        #expect(action("☐ 买菜\n", 5) == .normal)
        #expect(Checklist.newlineAction(in: "☐ 买菜", selection: NSRange(location: 0, length: 2)) == .normal)
    }

    @Test func boxHitTesting() {
        let s = "☐ 买菜\n普通\n☑ 完成" as NSString
        #expect(Checklist.isBoxHit(in: s, index: 0))
        #expect(Checklist.isBoxHit(in: s, index: 1))
        #expect(!Checklist.isBoxHit(in: s, index: 3))
        #expect(!Checklist.isBoxHit(in: s, index: 5))
        #expect(Checklist.isBoxHit(in: s, index: 8))
        #expect(!Checklist.isBoxHit(in: "", index: 0))
    }

    @Test func markdownConversion() {
        #expect(Checklist.markdownLine("  ☑  写周报 ") == .done("写周报"))
        #expect(Checklist.markdownLine("☐买菜") == .todo("买菜"))
        #expect(Checklist.markdownLine("普通 ☐") == .plain)
    }
}

@Suite struct ChecklistLayoutTests {
    let ink = NSColor(srgbRed: 0.24, green: 0.21, blue: 0.17, alpha: 1)
    let dim = NSColor(srgbRed: 0.56, green: 0.53, blue: 0.46, alpha: 1)
    var style: Checklist.Style { .init(textColor: ink, checkedColor: dim, font: .systemFont(ofSize: 15)) }
    let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15)]

    func paragraphStyle(_ t: NSAttributedString, at word: String) -> NSParagraphStyle? {
        t.attribute(.paragraphStyle, at: (t.string as NSString).range(of: word).location,
                    effectiveRange: nil) as? NSParagraphStyle
    }

    @Test func wrappedItemsLineUpAfterTheirBox() {
        let t = NSMutableAttributedString(string: "标题\n☐ 很长的一条待办\n☑ 已完成\n备注", attributes: body)
        Checklist.normalizeParagraphs(in: t)
        let item = paragraphStyle(t, at: "很长")
        #expect((item?.headIndent ?? 0) > 8 && item?.firstLineHeadIndent == 0)
        #expect((item?.paragraphSpacing ?? 0) > 0)
        #expect(paragraphStyle(t, at: "已完成")?.headIndent == item?.headIndent)
        #expect((paragraphStyle(t, at: "标题")?.headIndent ?? 0) == 0)
        #expect((paragraphStyle(t, at: "备注")?.headIndent ?? 0) == 0)
    }

    @Test func layoutIsStableAndUndoneWhenALineLeavesTheList() {
        let t = NSMutableAttributedString(string: "☐ 一\n☐ 二", attributes: body)
        Checklist.normalizeParagraphs(in: t)
        let once = NSAttributedString(attributedString: t)
        Checklist.normalizeParagraphs(in: t)
        #expect(t.isEqual(to: once))
        t.replaceCharacters(in: NSRange(location: 0, length: 2), with: "")
        Checklist.normalizeParagraphs(in: t)
        #expect((paragraphStyle(t, at: "一")?.headIndent ?? 0) == 0)
        #expect((paragraphStyle(t, at: "二")?.headIndent ?? 0) > 0)
    }

    @Test func titleStandsApartFromTheBodyOnScreenOnly() {
        for size in [11.0, 15.0, 24.0] {
            let titleFont = NSFont.systemFont(ofSize: size + 1, weight: .semibold)
            let bodyFont = NSFont.systemFont(ofSize: size)
            let t = NSMutableAttributedString(string: "周末计划\n", attributes: [.font: titleFont])
            t.append(NSAttributedString(string: "☐ 洗车\n☐ 复盘", attributes: [.font: bodyFont]))
            let stored = NSAttributedString(attributedString: t)
            Checklist.normalizeParagraphs(in: t, titleGap: true)
            let gap = paragraphStyle(t, at: "周末")?.paragraphSpacing ?? 0
            let item = paragraphStyle(t, at: "洗车")?.paragraphSpacing ?? 0
            #expect(item > 0 && gap >= item * 1.8, "size \(size): gap \(gap) vs items \(item)")
            #expect(gap <= titleFont.pointSize, "size \(size): gap \(gap) too loose")
            // Stored text keeps no gap; the text itself never changes.
            Checklist.normalizeParagraphs(in: t)
            #expect(t.string == stored.string)
            #expect((paragraphStyle(t, at: "周末")?.paragraphSpacing ?? 0) == 0)
        }
        // A title alone, or a title with nothing after it, gets no gap.
        for lone in ["周末计划", "周末计划\n"] {
            let t = NSMutableAttributedString(string: lone, attributes: body)
            Checklist.normalizeParagraphs(in: t, titleGap: true)
            #expect((paragraphStyle(t, at: "周末")?.paragraphSpacing ?? 0) == 0)
        }
        // Plain text written by another tool gets the gap too.
        let plainNote = Checklist.attributedText(fromPlain: "周末计划\n☐ 洗车", title: body, body: body,
                                                 style: style, titleGap: true)
        #expect((paragraphStyle(plainNote, at: "周末")?.paragraphSpacing ?? 0) > 0)
    }

    @Test func clearingDoneItemsRemovesWholeLines() {
        let t = NSAttributedString(string: "标题\n☑ 甲\n☐ 乙\n☑ 丙", attributes: body)
        let out = NSMutableAttributedString(attributedString: t)
        for e in Checklist.removeCheckedEdits(in: t) { out.replaceCharacters(in: e.range, with: e.replacement) }
        #expect(out.string == "标题\n☐ 乙")
        #expect(Checklist.removeCheckedEdits(in: out).isEmpty)
    }

    @Test func titleAndOpenCount() {
        let text = "\n  周末安排\n☐ 一\n☑ 二\n☐ 三"
        #expect(Checklist.title(of: text) == "周末安排")
        #expect(Checklist.title(of: "☐ 只有一条") == "只有一条")
        #expect(Checklist.openCount(in: text) == 2)
        #expect(Checklist.title(of: "") == "")
    }

    @Test func plainTextBecomesStyledRichText() {
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 16)]
        let t = Checklist.attributedText(fromPlain: "项目\n☐ 待办\n☑ 完成", title: title, body: body, style: style)
        #expect(t.string == "项目\n☐ 待办\n☑ 完成")
        #expect((t.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 16)
        let done = (t.string as NSString).range(of: "完成").location
        #expect(t.attribute(.strikethroughStyle, at: done, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        let open = (t.string as NSString).range(of: "待办").location
        #expect(t.attribute(.strikethroughStyle, at: open, effectiveRange: nil) == nil)
        #expect(((t.attribute(.paragraphStyle, at: open, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0) > 0)
    }

    @Test func colorsReadBackFromRichTextStillMatch() {
        let generic = NSColor(calibratedRed: 0.24, green: 0.21, blue: 0.17, alpha: 1)
        #expect(Checklist.sameColor(generic, ink))
    }
}
