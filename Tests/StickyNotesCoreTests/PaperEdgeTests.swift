import CoreGraphics
import Testing
@testable import StickyNotesCore

@Suite struct PaperEdgeTests {
    /// The strip keeps the docking geometry's thickness: 22 + 2 sheets of 2.
    @Test func thicknessIsTopSheetPlusTwoSheetsUnder() {
        #expect(PaperEdge.sheetDepth == 22)
        #expect(PaperEdge.thickness == 26)
    }

    @Test func sheetsUnderneathFollowTheStack() {
        #expect(PaperEdge.underCount(sheetCount: 0) == 0)
        #expect(PaperEdge.underCount(sheetCount: 1) == 0)
        #expect(PaperEdge.underCount(sheetCount: 2) == 1)
        #expect(PaperEdge.underCount(sheetCount: 3) == 2)
        #expect(PaperEdge.underCount(sheetCount: 9) == 2)
        let rail = CGRect(x: 0, y: 0, width: 120, height: 26)
        #expect(PaperEdge.sheets(in: rail, edge: .top, sheetCount: 1).count == 1)
        #expect(PaperEdge.sheets(in: rail, edge: .top, sheetCount: 4).count == 3)
    }

    @Test func lengthHoldsTheLabel() {
        // Title only: padding on both ends.
        #expect(PaperEdge.length(title: 60, count: nil) == 88)
        // With a count: the gap and the count too.
        #expect(PaperEdge.length(title: 60, count: 7) == 100)
        // Rounded up to whole points.
        #expect(PaperEdge.length(title: 60.2, count: nil) == 89)
        // Never shorter than the minimum.
        #expect(PaperEdge.length(title: 5, count: nil) == PaperEdge.minLength)
        #expect(PaperEdge.length(title: 0, count: 6) == PaperEdge.minLength)
    }

    /// Every sheet lies flush on the edge side of the rail; the ones
    /// underneath reach further out and are shorter at both ends, and the
    /// top sheet is drawn last.
    @Test(arguments: DockEdge.allCases)
    func sheetsAreFlushWithTheEdgeAndStaggered(edge: DockEdge) {
        let rail = edge.runsHorizontally ? CGRect(x: 10, y: 20, width: 120, height: 26)
                                         : CGRect(x: 10, y: 20, width: 26, height: 120)
        let sheets = PaperEdge.sheets(in: rail, edge: edge, sheetCount: 3)
        #expect(sheets.last == PaperEdge.sheet(at: 0, in: rail, edge: edge))
        for (index, s) in sheets.reversed().enumerated() {
            let i = CGFloat(index)
            switch edge {
            case .top: #expect(s.maxY == rail.maxY)
            case .bottom: #expect(s.minY == rail.minY)
            case .left: #expect(s.minX == rail.minX)
            case .right: #expect(s.maxX == rail.maxX)
            }
            let depth = edge.runsHorizontally ? s.height : s.width
            let length = edge.runsHorizontally ? s.width : s.height
            #expect(depth == 22 + 2 * i)
            #expect(length == 120 - 8 * i)
            #expect(rail.contains(s))
            // Centred along the rail.
            #expect(edge.runsHorizontally ? s.midX == rail.midX : s.midY == rail.midY)
        }
    }

    /// The outline's last-to-first side is the edge side with square
    /// corners; the two corners away from the edge are rounded.
    @Test(arguments: DockEdge.allCases)
    func outlineIsSquareOnTheEdgeSide(edge: DockEdge) {
        let rect = CGRect(x: 0, y: 0, width: edge.runsHorizontally ? 100 : 22, height: edge.runsHorizontally ? 22 : 100)
        let o = PaperEdge.outline(of: rect, edge: edge)
        #expect(o.count == 4)
        #expect(o.map(\.radius) == [0, 8, 8, 0])
        let a = o[3].point, b = o[0].point
        switch edge {
        case .top: #expect(a.y == rect.maxY && b.y == rect.maxY)
        case .bottom: #expect(a.y == rect.minY && b.y == rect.minY)
        case .left: #expect(a.x == rect.minX && b.x == rect.minX)
        case .right: #expect(a.x == rect.maxX && b.x == rect.maxX)
        }
        // The rounded corners are the two away from the edge.
        for c in o[1...2] {
            switch edge {
            case .top: #expect(c.point.y == rect.minY)
            case .bottom: #expect(c.point.y == rect.maxY)
            case .left: #expect(c.point.x == rect.maxX)
            case .right: #expect(c.point.x == rect.minX)
            }
        }
        // All four corners of the rectangle, once each.
        let expected: Set<String> = ["\(rect.minX),\(rect.minY)", "\(rect.maxX),\(rect.minY)",
                                     "\(rect.minX),\(rect.maxY)", "\(rect.maxX),\(rect.maxY)"]
        #expect(Set(o.map { "\($0.point.x),\($0.point.y)" }) == expected)
    }

    @Test func roundingNeverExceedsHalfTheSheet() {
        let tiny = CGRect(x: 0, y: 0, width: 10, height: 22)
        #expect(PaperEdge.outline(of: tiny, edge: .top).map(\.radius) == [0, 5, 5, 0])
    }

    /// Each family's title ink reads on its paper, and the count (the ink
    /// at `countOpacity`) still holds 3:1; sheets underneath are deeper.
    @Test(arguments: ColorFamily.allCases)
    func titleReadsOnThePaper(family: ColorFamily) {
        let paper = PaperEdge.paper(family)
        #expect(family.titleInk.contrast(with: paper) >= 4.5)
        var count = family.titleInk
        count.a = PaperEdge.countOpacity
        #expect(count.over(paper).contrast(with: paper) >= 3)
        #expect(PaperEdge.paper(family, depth: 1).luminance < paper.luminance)
        #expect(PaperEdge.paper(family, depth: 2).luminance < PaperEdge.paper(family, depth: 1).luminance)
        #expect(paper.a == 1)
    }

    /// The paper shows the family: different families, different papers.
    @Test func papersDifferByFamily() {
        let papers = Set(ColorFamily.allCases.map { "\(PaperEdge.paper($0))" })
        #expect(papers.count == ColorFamily.allCases.count)
    }
}
