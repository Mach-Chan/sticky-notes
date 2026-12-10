import CoreGraphics
import Testing
@testable import StickyNotesCore

@Suite struct CurlGeometryTests {
    let size = CGSize(width: 330, height: 540)

    @Test func flatPageHasNoFlap() {
        let s = CurlGeometry.shape(size: size, distance: 0, direction: CurlGeometry.diagonal)
        #expect(CurlGeometry.area(s.visible) == size.width * size.height)
        #expect(CurlGeometry.area(s.peeled) == 0)
    }

    @Test(arguments: [10.0, 44.0, 200.0, 500.0])
    func foldConservesPaper(distance: Double) {
        let u = CGVector(dx: 0.6, dy: 0.8)
        let s = CurlGeometry.shape(size: size, distance: CGFloat(distance), direction: u)
        let total = CurlGeometry.area(s.visible) + CurlGeometry.area(s.peeled)
        #expect(abs(total - size.width * size.height) < 0.01)
        // Folding moves paper but never changes its area.
        #expect(abs(CurlGeometry.area(s.flap) - CurlGeometry.area(s.peeled)) < 0.01)
    }

    @Test func liftedCornerLandsOnThePointer() {
        let pointer = CGPoint(x: 120, y: 90)
        let drag = CurlGeometry.drag(to: pointer, size: size)
        let s = CurlGeometry.shape(size: size, distance: drag.distance, direction: drag.direction)
        let corner = CurlGeometry.reflect(.zero, u: drag.direction, c: drag.distance / 2)
        #expect(abs(corner.x - pointer.x) < 0.001 && abs(corner.y - pointer.y) < 0.001)
        #expect(s.flap.contains { abs($0.x - pointer.x) < 0.001 && abs($0.y - pointer.y) < 0.001 })
    }

    @Test func dragProgressAndClamping() {
        let full = CurlGeometry.drag(to: CGPoint(x: 330, y: 540), size: size)
        #expect(abs(full.progress - 1) < 0.0001)
        let clamped = CurlGeometry.drag(to: CGPoint(x: -50, y: -50), size: size)
        #expect(clamped.distance > 0 && clamped.direction.dx > 0 && clamped.direction.dy > 0)
    }

    @Test func reflectionIsAnInvolution() {
        let u = CGVector(dx: 0.8, dy: 0.6)
        let p = CGPoint(x: 37, y: 211)
        let back = CurlGeometry.reflect(CurlGeometry.reflect(p, u: u, c: 50), u: u, c: 50)
        #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
    }

    @Test(arguments: [44.0, 200.0, 500.0])
    func roundedSheetFoldsItsRoundedCorner(distance: Double) {
        let r: CGFloat = 10
        let u = CGVector(dx: 0.6, dy: 0.8)
        let s = CurlGeometry.shape(size: size, distance: CGFloat(distance), direction: u, radius: r)
        let paper = CurlGeometry.area(CurlGeometry.outline(size: size, radius: r))
        // The rounded sheet has (4 − π)·r² less paper than the rectangle.
        #expect(abs(paper - (size.width * size.height - (4 - .pi) * r * r)) < 1.5)   // arcs drawn as chords
        #expect(abs(CurlGeometry.area(s.visible) + CurlGeometry.area(s.peeled) - paper) < 0.01)
        #expect(abs(CurlGeometry.area(s.flap) - CurlGeometry.area(s.peeled)) < 0.01)
        // Nothing peeled lies outside the rounded bottom-left corner.
        for p in s.peeled where p.x < r && p.y < r {
            #expect(hypot(p.x - r, p.y - r) <= r + 0.001)
        }
        #expect(!s.peeled.contains(.zero))
    }

    @Test func squareSheetIsTheRectangle() {
        #expect(CurlGeometry.outline(size: size, radius: 0)
                == [CGPoint(x: 0, y: 0), CGPoint(x: 330, y: 0), CGPoint(x: 330, y: 540), CGPoint(x: 0, y: 540)])
        // A radius larger than half the short side is clamped.
        let pill = CurlGeometry.outline(size: CGSize(width: 40, height: 20), radius: 50)
        #expect(CurlGeometry.bounds(pill).size.width <= 40.0001)
        #expect(CurlGeometry.bounds(pill).size.height <= 20.0001)
    }

    @Test func boundsOfPolygon() {
        let b = CurlGeometry.bounds([CGPoint(x: 3, y: 9), CGPoint(x: -2, y: 4), CGPoint(x: 7, y: 1)])
        #expect(b == CGRect(x: -2, y: 1, width: 9, height: 8))
        #expect(CurlGeometry.bounds([]).isNull)
    }
}

@Suite struct StackLayoutTests {
    let note = CGSize(width: 330, height: 540)

    @Test func stacksAreOriginsWithinThreePoints() {
        #expect(StackLayout.sameStack(CGPoint(x: 84, y: 383), CGPoint(x: 86.5, y: 381)))
        #expect(!StackLayout.sameStack(CGPoint(x: 84, y: 383), CGPoint(x: 87, y: 383)))
    }

    @Test func droppingMostlyOnTopPilesUp() {
        let a = CGRect(x: 100, y: 100, width: 330, height: 540)
        let moving = CGRect(x: 130, y: 90, width: 330, height: 540)
        #expect(StackLayout.snap(moving: moving, candidates: [a]) == .stack(onto: 0, origin: a.origin))
    }

    @Test func pileBeatsANearbyEdge() {
        let edge = CGRect(x: 0, y: 100, width: 120, height: 540)
        let pile = CGRect(x: 130, y: 100, width: 330, height: 540)
        let moving = CGRect(x: 128, y: 104, width: 330, height: 540)
        #expect(StackLayout.snap(moving: moving, candidates: [edge, pile]) == .stack(onto: 1, origin: pile.origin))
    }

    @Test func snapsFlushToTheRightEdgeAndAlignsTops() {
        let a = CGRect(x: 100, y: 100, width: 300, height: 300)
        let moving = CGRect(x: 410, y: 95, width: 200, height: 300)
        #expect(StackLayout.snap(moving: moving, candidates: [a]) == .edge(origin: CGPoint(x: 400, y: 100)))
    }

    @Test func snapsBelowAndAlignsLeftEdges() {
        let a = CGRect(x: 100, y: 500, width: 300, height: 300)
        let moving = CGRect(x: 108, y: 210, width: 300, height: 280)
        #expect(StackLayout.snap(moving: moving, candidates: [a]) == .edge(origin: CGPoint(x: 100, y: 220)))
    }

    @Test func farAwayDoesNothing() {
        let a = CGRect(x: 100, y: 100, width: 300, height: 300)
        #expect(StackLayout.snap(moving: CGRect(x: 700, y: 100, width: 200, height: 200), candidates: [a]) == .none)
        #expect(StackLayout.snap(moving: CGRect(x: 700, y: 100, width: 200, height: 200), candidates: []) == .none)
    }


    @Test func newNotesNeverLandOnAnExistingStack() {
        let base = CGPoint(x: 605, y: 348)
        #expect(StackLayout.cascadeOrigin(base: base, occupied: []) == base)
        let next = StackLayout.cascadeOrigin(base: base, occupied: [base])
        #expect(next == CGPoint(x: 631, y: 322))
        let crowded = (0..<8).map { CGPoint(x: base.x + CGFloat($0) * 26, y: base.y - CGFloat($0) * 26) }
        let last = StackLayout.cascadeOrigin(base: base, occupied: crowded)
        #expect(!crowded.contains { StackLayout.sameStack($0, last) })
    }

    @Test func noteOnADisconnectedDisplayIsBroughtBack() throws {
        let screen = CGRect(x: 0, y: 87, width: 1470, height: 836)
        let lost = CGRect(x: 1471, y: 263, width: 330, height: 540)
        let rescued = try #require(StackLayout.rescuedFrame(lost, screens: [screen]))
        #expect(screen.contains(rescued))
        #expect(rescued.size == lost.size)
        #expect(rescued.origin == CGPoint(x: 1140, y: 263))
    }

    @Test func reachableNotesStayWhereTheyAre() {
        let screen = CGRect(x: 0, y: 87, width: 1470, height: 836)
        #expect(StackLayout.rescuedFrame(CGRect(x: 1300, y: 383, width: 330, height: 540), screens: [screen]) == nil)
        #expect(StackLayout.rescuedFrame(CGRect(x: 84, y: 383, width: 330, height: 540), screens: [screen]) == nil)
        #expect(StackLayout.rescuedFrame(CGRect(x: 5000, y: 0, width: 10, height: 10), screens: []) == nil)
    }

    @Test func clampKeepsTheTopReachable() {
        let screen = CGRect(x: 0, y: 87, width: 800, height: 400)
        let tall = StackLayout.clamp(CGRect(x: -50, y: 0, width: 300, height: 600), into: screen)
        #expect(tall.minX == 0 && tall.maxY == screen.maxY)
    }
}
