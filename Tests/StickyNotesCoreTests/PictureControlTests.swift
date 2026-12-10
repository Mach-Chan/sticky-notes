import Testing
@testable import StickyNotesCore

/// The note's controls (toolbar icons, close, plus, stack count, grip) on a
/// background picture, at every strength the 浓淡 slider allows.
@Suite struct PictureControlTests {

    /// Sheets of one grey from black to white, and the test pictures as a
    /// note shows them.
    static let samples: [(String, [RGBA])] = {
        let greys = (0...20).map { i -> (String, [RGBA]) in
            let v = Double(i) / 20
            return ("grey \(v)", [RGBA(r: v, g: v, b: v, a: 1)])
        }
        let pictures = TestPicture.allCases.map {
            ($0.rawValue, PictureReadability.pixels(of: PictureStore.preparedForDisplay($0.image)))
        }
        return greys + pictures
    }()

    /// The veil the strips under the controls show: the note's own, with
    /// the pad laid over it.
    static func underControls(veil: Double, controlVeil: Double) -> Double {
        let pad = PictureReadability.padOpacity(veil: veil, controlVeil: controlVeil)
        return 1 - (1 - veil) * (1 - pad)
    }

    @Test func controlsReadAtEveryStrength() {
        for (name, pixels) in Self.samples {
            let controlVeil = PictureReadability.controlVeil(for: pixels)
            for step in 0...19 {
                let veil = Double(step) * 0.05   // 0…0.95, the slider's range
                let shown = Self.underControls(veil: veil, controlVeil: controlVeil)
                let worst = PictureReadability.worstControl(on: pixels, veil: shown)
                #expect(worst >= PictureReadability.controlMinimum - 1e-9, "\(name) at veil \(veil): \(worst)")
            }
        }
    }

    /// What the report showed: under the toolbar the sheet was #5E717E, the
    /// grey of glass (#6E6E73) on it about 1.05:1.
    @Test func midToneSheetFromTheReport() {
        let sheet = RGBA(hex: 0x5E717E)
        #expect(RGBA(hex: 0x6E6E73).contrast(with: sheet) < 1.2)
        let controlVeil = PictureReadability.controlVeil(for: [sheet])
        #expect(controlVeil > 0)
        #expect(PictureReadability.worstControl(on: [sheet], veil: controlVeil) >= PictureReadability.controlMinimum)
    }

    /// At the automatic veil there is never a pad: the controls' ink needs
    /// less than body text does.
    @Test func noPadAtTheAutomaticVeil() {
        for (name, pixels) in Self.samples {
            let automatic = PictureReadability.veil(for: pixels)
            let controlVeil = PictureReadability.controlVeil(for: pixels)
            #expect(controlVeil <= automatic, "\(name): \(controlVeil) > \(automatic)")
            #expect(PictureReadability.padOpacity(veil: automatic, controlVeil: controlVeil) == 0, "\(name)")
        }
    }

    @Test func brightPicturesNeedNoPad() {
        #expect(PictureReadability.controlVeil(for: [RGBA(r: 1, g: 1, b: 1, a: 1)]) == 0)
        #expect(PictureReadability.controlVeil(for: PictureReadability.pixels(of: TestPicture.bright.image)) == 0)
        #expect(PictureReadability.controlVeil(for: []) == 0)
    }

    @Test func padMakesUpTheDifferenceOnly() {
        #expect(PictureReadability.padOpacity(veil: 0.5, controlVeil: 0.4) == 0)
        #expect(PictureReadability.padOpacity(veil: 0.4, controlVeil: 0.4) == 0)
        #expect(abs(Self.underControls(veil: 0.1, controlVeil: 0.4) - 0.4) < 1e-12)
        #expect(abs(Self.underControls(veil: 0, controlVeil: 0.52) - 0.52) < 1e-12)
    }
}
