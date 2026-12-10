import Testing
@testable import StickyNotesCore

@Suite struct NoteColorTests {
    /// The presets of earlier versions, and the families they show as.
    static let earlierPresets: [(UInt32, ColorFamily)] = [
        (0xF0EEE6, .neutral),   // 象牙
        (0xE8DCC3, .yellow),    // 曼尼拉 (default for new notes)
        (0xE6CCBB, .coral),     // 陶土
        (0xE4D0CC, .rose),      // 玫瑰灰
        (0xD6DFD0, .green),     // 鼠尾草
        (0xD3DDE6, .blue),      // 雾蓝
        (0xDCD6E4, .violet),    // 薰衣草
        (0xE0DEDA, .neutral),   // 云灰
    ]

    @Test func earlierPresetsKeepTheirFamily() {
        for (hex, family) in Self.earlierPresets {
            #expect(ColorFamily(RGBA(hex: hex)) == family, "\(String(hex, radix: 16))")
        }
        #expect(ColorFamily(NoteData.defaultBackground) == .yellow)
    }

    @Test func pickingAFamilyStoresAColourOfThatFamily() {
        for family in ColorFamily.allCases {
            #expect(ColorFamily(family.storedColor) == family)
        }
    }

    @Test func greysAndBlackAreNeutral() {
        #expect(ColorFamily(RGBA(r: 0, g: 0, b: 0, a: 1)) == .neutral)
        #expect(ColorFamily(RGBA(r: 1, g: 1, b: 1, a: 1)) == .neutral)
        #expect(ColorFamily(RGBA(r: 0.5, g: 0.5, b: 0.51, a: 1)) == .neutral)
    }

    /// Titles are set in the family's title ink: well readable on the usual
    /// sheet, and still clear on the darkest sheet measured (a dark code
    /// editor behind the glass, rendered without the material's own
    /// lightening, which only makes the real sheet lighter).
    @Test func titleInksAreReadable() {
        let usual = RGBA(hex: 0xF4F4F6), darkest = RGBA(hex: 0xC5C5C5)
        for family in ColorFamily.allCases {
            #expect(family.titleInk.contrast(with: usual) >= 5.5, "\(family)")
            #expect(family.titleInk.contrast(with: darkest) >= 3.9, "\(family)")
        }
    }

    @Test func contrastMatchesWCAG() {
        let black = RGBA(hex: 0x000000), white = RGBA(hex: 0xFFFFFF)
        #expect(abs(black.contrast(with: white) - 21) < 0.001)
        #expect(abs(white.contrast(with: white) - 1) < 0.001)
        #expect(abs(RGBA(hex: 0x767676).contrast(with: white) - 4.54) < 0.01)
    }

    @Test func everyFamilyLooksDifferent() {
        let accents = Set(ColorFamily.allCases.map { "\($0.accent)" })
        let inks = Set(ColorFamily.allCases.map { "\($0.titleInk)" })
        #expect(accents.count == ColorFamily.allCases.count && inks.count == ColorFamily.allCases.count)
    }
}
