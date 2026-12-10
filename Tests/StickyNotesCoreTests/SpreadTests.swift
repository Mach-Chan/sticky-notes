import CoreGraphics
import Foundation
import Testing
@testable import StickyNotesCore

@Suite struct SpreadTests {
    /// The visible area of the 1470×956 pt screen the notes were laid out on.
    let screen = CGRect(x: 0, y: 85, width: 1470, height: 838)

    func stack(_ count: Int, at origin: CGPoint, size: CGSize = CGSize(width: 330, height: 540)) -> [CGRect] {
        Array(repeating: CGRect(origin: origin, size: size), count: count)
    }

    /// Each sheet shows at least `side` of its leading end (where its title
    /// is) past the sheet after it, which lies over it.
    func titlesShow(_ frames: [CGRect], horizontal: Bool, side: CGFloat) -> Bool {
        zip(frames, frames.dropFirst()).allSatisfy { a, b in
            horizontal ? b.minX - a.minX >= side : a.maxY - b.maxY >= side
        }
    }

    @Test func aDockedStackSpreadsAlongItsEdgeAndStaysOnScreen() {
        // Five tall sheets docked at the top: they do not fit side by side,
        // so each overlaps the one before by the same amount.
        let docked = stack(5, at: CGPoint(x: 770, y: 383))
        let row = StackLayout.spreadFrames(docked, edge: .top, in: screen)
        #expect(row.count == 5)
        #expect(row.allSatisfy { $0.maxY == screen.maxY && $0.size == docked[0].size })
        #expect(row.first!.minX == 12 && row.last!.maxX == screen.maxX - 12)
        #expect(zip(row, row.dropFirst()).allSatisfy { $1.minX - $0.minX == 279 })
        #expect(titlesShow(row, horizontal: true, side: 200))
    }

    @Test func sheetsThatFitSitSideBySideAroundTheStack() {
        let open = stack(3, at: CGPoint(x: 600, y: 300), size: CGSize(width: 260, height: 260))
        let row = StackLayout.spreadFrames(open, edge: nil, in: screen)
        #expect(zip(row, row.dropFirst()).allSatisfy { $1.minX == $0.maxX + 12 })
        #expect(abs((row.first!.minX + row.last!.maxX) / 2 - open[0].midX) < 0.5)
        #expect(row.allSatisfy { $0.maxY == open[0].maxY })
        // Near the right edge the row moves in to stay on screen.
        let edge = StackLayout.spreadFrames(stack(3, at: CGPoint(x: 1300, y: 300), size: CGSize(width: 260, height: 260)),
                                            edge: nil, in: screen)
        #expect(edge.last!.maxX == screen.maxX - 12)
        #expect(edge.allSatisfy { screen.contains($0) })
    }

    @Test func manySheetsNeverLeaveTheScreen() {
        // The earlier fan-out pushed these off the right of the screen.
        for (count, size, origin) in [(7, CGSize(width: 330, height: 540), CGPoint(x: 600, y: 383)),
                                      (8, CGSize(width: 260, height: 260), CGPoint(x: 605, y: 374)),
                                      (10, CGSize(width: 260, height: 260), CGPoint(x: 605, y: 374))] {
            let row = StackLayout.spreadFrames(stack(count, at: origin, size: size), edge: nil, in: screen)
            #expect(row.allSatisfy { screen.contains($0) }, "\(count) sheets")
            #expect(titlesShow(row, horizontal: true, side: 100), "\(count) sheets")
        }
    }

    @Test func sideEdgesSpreadInAColumnTopToBottom() {
        let left = StackLayout.spreadFrames(stack(3, at: CGPoint(x: 0, y: 300), size: CGSize(width: 260, height: 300)),
                                            edge: .left, in: screen)
        #expect(left.allSatisfy { $0.minX == screen.minX && screen.contains($0) })
        #expect(titlesShow(left, horizontal: false, side: 100))
        let right = StackLayout.spreadFrames(stack(3, at: CGPoint(x: 1134, y: 255), size: CGSize(width: 336, height: 540)),
                                             edge: .right, in: screen)
        #expect(right.allSatisfy { $0.maxX == screen.maxX && screen.contains($0) })
        #expect(right.first!.maxY == screen.maxY - 12 && right.last!.minY == screen.minY + 12)
        #expect(titlesShow(right, horizontal: false, side: 100))
        let bottom = StackLayout.spreadFrames(stack(2, at: CGPoint(x: 400, y: 85)), edge: .bottom, in: screen)
        #expect(bottom.allSatisfy { $0.minY == screen.minY })
    }

    @Test func sheetsOfDifferentSizesKeepTheirSizes() {
        let mixed = [CGRect(x: 217, y: 350, width: 351, height: 573), CGRect(x: 217, y: 350, width: 325, height: 531)]
        let row = StackLayout.spreadFrames(mixed, edge: .top, in: screen)
        #expect(row.map(\.size) == mixed.map(\.size))
        #expect(row.allSatisfy { $0.maxY == screen.maxY })
        #expect(row[1].minX == row[0].maxX + 12)
    }

    // MARK: - Files written while a stack was fanned out

    func fanned(_ id: String, _ group: String, rank: Int, at x: Double, _ y: Double,
                from mark: (Double, Double), edge: DockEdge? = nil) -> NoteData {
        var n = sampleNote(id, x: x, y: y, docked: edge != nil)
        n.dockEdge = edge?.rawValue
        n.text = "note \(id)"
        n.fanOut = FanOutMark(group: group, rank: rank, x: mark.0, y: mark.1)
        return n
    }

    /// The latest notes file: 0091 and 4EF9 one fan-out (docked at the top
    /// before), B86C and A4CE the last sheets left of two others.
    var latestFile: [NoteData] {
        [fanned("B86C", "8496", rank: 1, at: 493, 392, from: (754, 383), edge: .top),
         fanned("4EF9", "611A", rank: 1, at: 344, 349, from: (217, 349), edge: .top),
         fanned("0091", "611A", rank: 0, at: 217, 350, from: (217, 350), edge: .top),
         fanned("A4CE", "298B", rank: 1, at: 1134, 255, from: (268, 279), edge: .right)]
    }

    @Test func aFannedOutStackComesBackTogetherAndDocked() {
        let settled = StackLayout.settlingFannedOut(latestFile)
        #expect(settled.map(\.id) == ["B86C", "0091", "4EF9", "A4CE"])   // back → front by rank
        let pair = settled.filter { $0.id == "0091" || $0.id == "4EF9" }
        #expect(pair.allSatisfy { $0.x == 217 && $0.y == 350 && $0.dockedEdge == .top })
        // The last sheets left of a fan-out stay where they are.
        #expect(settled[0].frame.origin == CGPoint(x: 493, y: 392) && settled[0].dockedEdge == .top)
        #expect(settled[3].frame.origin == CGPoint(x: 1134, y: 255) && settled[3].dockedEdge == .right)
        #expect(settled.allSatisfy { $0.fanOut == nil })
    }

    @Test func settlingLosesNothingAndWritesNoMarks() throws {
        let file = latestFile
        let settled = StackLayout.settlingFannedOut(file)
        #expect(settled.count == file.count)
        for note in file {
            let after = try #require(settled.first { $0.id == note.id })
            #expect(after.rtfBase64 == note.rtfBase64 && after.text == note.text && after.background == note.background
                    && after.width == note.width && after.height == note.height && after.opacity == note.opacity)
        }
        let written = String(decoding: try NoteStore.encode(settled), as: UTF8.self)
        #expect(!written.contains("fanOut"))
    }

    @Test func aFanOutNeverDockedStaysUndockedAndPiledSheetsStay() {
        let notes = [
            fanned("a", "g", rank: 0, at: 100, 200, from: (100, 200)),
            fanned("b", "g", rank: 1, at: 215, 180, from: (100, 200)),
            fanned("c", "g", rank: 2, at: 900, 400, from: (100, 200)),   // piled onto x since
            sampleNote("x", x: 900, y: 400),
            fanned("d", "g", rank: 3, at: 445, 140, from: (100, 200)),
        ]
        let settled = StackLayout.settlingFannedOut(notes)
        let place = Dictionary(uniqueKeysWithValues: settled.map { ($0.id, $0.frame.origin) })
        #expect(place["a"] == CGPoint(x: 100, y: 200) && place["b"] == place["a"] && place["d"] == place["a"])
        #expect(place["c"] == CGPoint(x: 900, y: 400))
        #expect(settled.allSatisfy { $0.docked == false && $0.fanOut == nil })
        // Some docked, some not (the earlier gather left them so): one way.
        var mixed = notes
        mixed[1].docked = true
        mixed[1].dockEdge = DockEdge.left.rawValue
        #expect(StackLayout.settlingFannedOut(mixed).filter { ["a", "b", "d"].contains($0.id) }
            .allSatisfy { $0.dockedEdge == .left })
    }

    @Test func markIsOptionalAndStillRead() throws {
        let old = #"[{"id":"n","rtfBase64":"","x":1,"y":2,"width":3,"height":4,"background":{"r":1,"g":1,"b":1,"a":1},"opacity":1}]"#
        let decoded = try JSONDecoder().decode([NoteData].self, from: Data(old.utf8))
        #expect(decoded[0].fanOut == nil)
        var note = decoded[0]
        note.fanOut = FanOutMark(group: "g", rank: 2, x: 10, y: 20)
        let again = try JSONDecoder().decode(NoteData.self, from: JSONEncoder().encode(note))
        #expect(again.fanOut == note.fanOut)
    }
}
