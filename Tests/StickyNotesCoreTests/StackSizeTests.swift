import CoreGraphics
import Testing
@testable import StickyNotesCore

@Suite struct StackSizeTests {
    let small = CGSize(width: 260, height: 380)
    let big = CGSize(width: 336, height: 540)

    @Test func aPiledSheetGivesBackItsOwnSizeWhenItLeaves() {
        var sizes = OwnSizes()
        sizes.piled("small", size: small, onto: big)
        #expect(sizes.size(of: "small") == small)
        #expect(sizes.leave("small") == small)
        #expect(sizes.size(of: "small") == nil)         // dragged out once: nothing left to give back
    }

    @Test func movingFromStackToStackKeepsTheFirstSize() {
        var sizes = OwnSizes()
        sizes.piled("a", size: small, onto: big)
        sizes.piled("a", size: big, onto: CGSize(width: 400, height: 400))
        #expect(sizes.size(of: "a") == small)
    }

    @Test func aSheetOfTheStacksSizeHasNothingToGiveBack() {
        var sizes = OwnSizes()
        sizes.piled("same", size: big, onto: big)
        #expect(sizes.size(of: "same") == nil)
    }

    @Test func sheetsNoLongerInAStackAreForgotten() {
        var sizes = OwnSizes()
        sizes.piled("a", size: small, onto: big)
        sizes.piled("b", size: small, onto: big)
        sizes.keep(only: ["b"])
        #expect(sizes.size(of: "a") == nil && sizes.size(of: "b") == small)
    }

    @Test func takingBackItsSizeKeepsTheTopLeftCorner() {
        let inStack = CGRect(x: 600, y: 300, width: big.width, height: big.height)
        let out = StackLayout.resized(inStack, to: small)
        #expect(out.size == small && out.minX == inStack.minX && out.maxY == inStack.maxY)
    }
}
