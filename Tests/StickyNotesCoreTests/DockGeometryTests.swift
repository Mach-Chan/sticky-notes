import CoreGraphics
import Foundation
import Testing
@testable import StickyNotesCore

/// Docking at any screen edge, on a 1470×956 display whose visible area
/// leaves out a 33 pt menu bar and an 87 pt Dock.
@Suite struct DockGeometryTests {
    let visible = CGRect(x: 0, y: 87, width: 1470, height: 836)
    let size = CGSize(width: 330, height: 540)

    func note(x: CGFloat, y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }

    @Test func eachEdgeDocksWhenTouchedOrPushedPast() {
        #expect(StackLayout.dockEdge(for: note(x: 600, y: 380), in: visible) == .top)       // 3 pt short of the menu bar
        #expect(StackLayout.dockEdge(for: note(x: 600, y: 400), in: visible) == .top)       // pushed under it
        #expect(StackLayout.dockEdge(for: note(x: 4, y: 200), in: visible) == .left)
        #expect(StackLayout.dockEdge(for: note(x: -60, y: 200), in: visible) == .left)
        #expect(StackLayout.dockEdge(for: note(x: 1470 - 330 + 2, y: 200), in: visible) == .right)
        #expect(StackLayout.dockEdge(for: note(x: 600, y: 90), in: visible) == .bottom)
    }

    @Test func notesInTheOpenDoNotDock() {
        #expect(StackLayout.dockEdge(for: note(x: 600, y: 200), in: visible) == nil)
        #expect(StackLayout.dockEdge(for: note(x: 9, y: 200), in: visible) == nil)          // just beyond tolerance
        #expect(StackLayout.dockEdge(for: note(x: 600, y: 370), in: visible) == nil)
    }

    @Test func inACornerTheDeeperEdgeWins() {
        // 2 pt under the menu bar but 30 pt past the left edge: left.
        #expect(StackLayout.dockEdge(for: note(x: -30, y: 385), in: visible) == .left)
        // 40 pt under the menu bar, 1 pt from the left edge: top.
        #expect(StackLayout.dockEdge(for: note(x: 1, y: 423), in: visible) == .top)
        // Exactly flush with both: top keeps its priority.
        #expect(StackLayout.dockEdge(for: note(x: 0, y: 383), in: visible) == .top)
    }

    @Test func blockedEdgesAreSkipped() {
        let f = note(x: -30, y: 385)
        #expect(StackLayout.dockEdge(for: f, in: visible, excluding: [.left]) == .top)
        #expect(StackLayout.dockEdge(for: note(x: 4, y: 200), in: visible, excluding: [.left]) == nil)
    }

    @Test func displaysSideBySideBlockTheSharedEdge() {
        let laptop = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let external = CGRect(x: 1470, y: -200, width: 2560, height: 1440)
        let above = CGRect(x: 0, y: 956, width: 1470, height: 956)
        let below = CGRect(x: 200, y: -1080, width: 1920, height: 1080)
        let screens = [laptop, external, above, below]
        #expect(StackLayout.blockedEdges(of: laptop, among: screens) == [.right, .bottom])
        #expect(StackLayout.blockedEdges(of: external, among: screens) == [.left])
        // A display above never blocks the top edge: each has its own menu bar.
        #expect(!StackLayout.blockedEdges(of: laptop, among: [laptop, above]).contains(.top))
        #expect(StackLayout.blockedEdges(of: laptop, among: [laptop]).isEmpty)
        // Displays that only meet at a corner share no edge.
        let corner = CGRect(x: 1470, y: 956, width: 1000, height: 800)
        #expect(StackLayout.blockedEdges(of: laptop, among: [laptop, corner]).isEmpty)
    }

    @Test func dockedFrameIsFlushAndStaysOnScreen() {
        #expect(StackLayout.dockedFrame(note(x: 600, y: 380), edge: .top, in: visible) == note(x: 600, y: 923 - 540))
        #expect(StackLayout.dockedFrame(note(x: 600, y: 90), edge: .bottom, in: visible) == note(x: 600, y: 87))
        #expect(StackLayout.dockedFrame(note(x: -60, y: 200), edge: .left, in: visible) == note(x: 0, y: 200))
        #expect(StackLayout.dockedFrame(note(x: 1200, y: 200), edge: .right, in: visible) == note(x: 1140, y: 200))
        // Slid along the edge just enough to be fully reachable.
        #expect(StackLayout.dockedFrame(note(x: 1300, y: 400), edge: .top, in: visible).minX == 1140)
        #expect(StackLayout.dockedFrame(note(x: -40, y: 60), edge: .left, in: visible).minY == 87)
        #expect(StackLayout.dockedFrame(note(x: 1200, y: 600), edge: .right, in: visible).maxY == 923)
    }

    @Test func stripsLieAlongTheirEdge() {
        let top = StackLayout.dockedFrame(note(x: 600, y: 380), edge: .top, in: visible)
        #expect(StackLayout.stripFrame(for: top, edge: .top, in: visible, thickness: 16)
                == CGRect(x: 600, y: 907, width: 330, height: 16))
        let bottom = StackLayout.dockedFrame(note(x: 600, y: 90), edge: .bottom, in: visible)
        #expect(StackLayout.stripFrame(for: bottom, edge: .bottom, in: visible, thickness: 16)
                == CGRect(x: 600, y: 87, width: 330, height: 16))
        let left = StackLayout.dockedFrame(note(x: -5, y: 200), edge: .left, in: visible)
        #expect(StackLayout.stripFrame(for: left, edge: .left, in: visible, thickness: 16)
                == CGRect(x: 0, y: 200, width: 16, height: 540))
        let right = StackLayout.dockedFrame(note(x: 1200, y: 200), edge: .right, in: visible)
        #expect(StackLayout.stripFrame(for: right, edge: .right, in: visible, thickness: 16)
                == CGRect(x: 1454, y: 200, width: 16, height: 540))
    }

    @Test func shortStripsAreCentredOnTheNote() {
        let top = StackLayout.dockedFrame(note(x: 600, y: 380), edge: .top, in: visible)
        #expect(StackLayout.stripFrame(for: top, edge: .top, in: visible, thickness: 24, length: 150)
                == CGRect(x: 690, y: 899, width: 150, height: 24))
        let left = StackLayout.dockedFrame(note(x: 0, y: 200), edge: .left, in: visible)
        #expect(StackLayout.stripFrame(for: left, edge: .left, in: visible, thickness: 24, length: 140)
                == CGRect(x: 0, y: 400, width: 24, height: 140))
        // Longer than the side: the whole side.
        #expect(StackLayout.stripFrame(for: top, edge: .top, in: visible, thickness: 24, length: 900).width == 330)
    }
}

@Suite struct DockEdgeStorageTests {
    @Test func olderFilesDockAtTheTop() throws {
        let notes = try JSONDecoder().decode([NoteData].self, from: Data(legacyNotesJSON.utf8))
        #expect(notes[0].docked == true && notes[0].dockEdge == nil)
        #expect(notes[0].dockedEdge == .top)
        #expect(notes[1].dockedEdge == nil)   // never docked
        #expect(notes[2].dockedEdge == nil)   // docked: false
    }

    @Test func edgeRoundTripsAndUnknownValuesMeanTop() throws {
        var note = sampleNote("A", docked: true)
        note.dockEdge = DockEdge.left.rawValue
        let back = try JSONDecoder().decode(NoteData.self, from: JSONEncoder().encode(note))
        #expect(back.dockedEdge == .left)
        note.dockEdge = "diagonal"
        #expect(note.dockedEdge == .top)
        note.docked = false
        #expect(note.dockedEdge == nil)
    }
}
