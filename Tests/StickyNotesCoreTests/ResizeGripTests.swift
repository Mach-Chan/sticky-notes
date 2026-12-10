import CoreGraphics
import Testing
@testable import StickyNotesCore

@Suite struct ResizeGripTests {
    let note = CGRect(x: 100, y: 300, width: 260, height: 260)
    let minimum = CGSize(width: 190, height: 130)

    /// The grip is a square big enough to hit without aiming (it used to be
    /// the system's few-point edge band).
    @Test func gripIsEasyToHit() {
        #expect(StackLayout.resizeGripSide == 22)
    }

    @Test func draggingTheCornerKeepsTheTopLeft() {
        // Right and down (screen y up) grows both ways.
        let r = StackLayout.resized(note, dx: 40, dy: -60, minimum: minimum)
        #expect(r == CGRect(x: 100, y: 240, width: 300, height: 320))
        #expect(r.minX == note.minX && r.maxY == note.maxY)
    }

    @Test func neverBelowTheMinimum() {
        let r = StackLayout.resized(note, dx: -500, dy: 500, minimum: minimum)
        #expect(r.size == minimum && r.minX == note.minX && r.maxY == note.maxY)
    }

    /// A stack resizes as one: its sheets keep a shared origin, also when
    /// one of them reaches its minimum first.
    @Test func aStackStaysAStack() {
        let tall = CGRect(x: 100, y: 300, width: 260, height: 300)
        let rs = StackLayout.resized([note, tall], dx: -200, dy: 200, minimum: minimum)
        #expect(rs[0].origin == rs[1].origin)
        #expect(rs[0].size == minimum && rs[1].height == 300 - 130 && rs[1].width == 190)
        let grown = StackLayout.resized([note, tall], dx: 30, dy: -30, minimum: minimum)
        #expect(grown[0].origin == grown[1].origin && grown[0].width == 290 && grown[1].height == 330)
    }

    @Test func noMoveNoChange() {
        #expect(StackLayout.resized(note, dx: 0, dy: 0, minimum: minimum) == note)
    }
}
