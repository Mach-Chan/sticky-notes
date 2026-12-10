import Testing
@testable import StickyNotesCore

@Suite struct SheetEdgeTests {
    @Test func oneFaintHairlineOnTheEdge() {
        #expect(SheetEdge.width == 0.5)
        #expect(SheetEdge.ink == RGBA(r: 0, g: 0, b: 0, a: 0.10))
        // The line's outer side is the edge: nothing of it falls outside.
        #expect(SheetEdge.inset == SheetEdge.width / 2)
    }

    @Test func cornersStayConcentric() {
        #expect(SheetEdge.concentricRadius(10, side: 200) == 9.75)
        #expect(SheetEdge.concentricRadius(16, side: 200, inset: 1) == 15)
        // A radius larger than half the sheet is capped like the sheet's own.
        #expect(SheetEdge.concentricRadius(16, side: 20) == 9.75)
        #expect(SheetEdge.concentricRadius(0, side: 200) == 0)
    }

    /// On the white sheet the line shows, but stays quiet.
    @Test func quietOnTheSheet() {
        let sheet = RGBA(r: 1, g: 1, b: 1, a: 1)
        let line = SheetEdge.ink.over(sheet)
        let ratio = line.contrast(with: sheet)
        #expect(ratio > 1.15 && ratio < 1.4)
    }
}
