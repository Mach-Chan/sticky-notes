import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import StickyNotesCore

/// The pictures drawn by `Scripts/make_test_pictures.swift`.
enum TestPicture: String, CaseIterable {
    case bright, dark, busy, text

    var url: URL { Bundle.module.url(forResource: rawValue, withExtension: "jpg", subdirectory: "Resources/pictures")! }

    var image: CGImage {
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(src, 0, nil)!
    }
}

/// A picture file of any size, half transparent, written as PNG.
func writePNG(width: Int, height: Int, in dir: URL, name: String = "big.png") throws -> URL {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.8, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
    let url = dir.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(dest))
    return url
}

@Suite struct PictureStoreTests {

    @Test func bigPicturesAreScaledDownAndFlattened() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let source = try writePNG(width: 4000, height: 3000, in: dir)
        let name = try store.importPicture(from: source)
        #expect(PictureStore.isPictureName(name))
        let stored = try #require(store.image(named: name))
        #expect(max(stored.width, stored.height) == PictureStore.maxPixelSize)
        #expect(stored.width * 3 == stored.height * 4)
        #expect(stored.alphaInfo == .none || stored.alphaInfo == .noneSkipLast || stored.alphaInfo == .noneSkipFirst)
        // The transparent half became white, not black.
        let px = PictureReadability.pixels(of: stored, side: 4)
        #expect(px[3].r > 0.97 && px[3].g > 0.97 && px[3].b > 0.97)
        let size = try #require(try FileManager.default.attributesOfItem(
            atPath: store.url(for: name)!.path)[.size] as? Int)
        #expect(size < 400_000)
    }

    @Test func smallPicturesAreNotEnlarged() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let name = try store.importPicture(from: try writePNG(width: 300, height: 200, in: dir))
        let stored = try #require(store.image(named: name))
        #expect(stored.width == 300 && stored.height == 200)
    }

    @Test func thePictureStaysWhenTheOriginalIsGone() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let source = dir.appendingPathComponent("moved-away.jpg")
        try FileManager.default.copyItem(at: TestPicture.dark.url, to: source)
        let name = try store.importPicture(from: source)
        try FileManager.default.removeItem(at: source)
        #expect(store.image(named: name) != nil)
    }

    @Test func theSamePictureIsStoredOnce() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let a = try store.importPicture(from: TestPicture.busy.url)
        let b = try store.importPicture(from: TestPicture.busy.url)
        let c = try store.importPicture(from: TestPicture.bright.url)
        #expect(a == b && a != c)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count == 2)
    }

    @Test func somethingElseIsRejected() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let text = dir.appendingPathComponent("note.txt")
        try Data("not a picture".utf8).write(to: text)
        #expect(throws: PictureStore.ImportError.unreadable) { try store.importPicture(from: text) }
        #expect(throws: PictureStore.ImportError.unreadable) {
            try store.importPicture(from: dir.appendingPathComponent("missing.png"))
        }
    }

    @Test func unusedPicturesAreRemovedAndNothingElse() throws {
        let dir = try makeTempDir()
        let store = PictureStore(directory: dir.appendingPathComponent("backgrounds"))
        let kept = try store.importPicture(from: TestPicture.bright.url)
        let dropped = try store.importPicture(from: TestPicture.dark.url)
        let foreign = store.directory.appendingPathComponent("mine.jpg")
        try Data("x".utf8).write(to: foreign)
        #expect(store.removeUnused(keeping: [kept]) == [dropped])
        #expect(store.image(named: kept) != nil && store.image(named: dropped) == nil)
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        #expect(store.removeUnused(keeping: [kept]).isEmpty)
    }

    /// notes.json can be written by other tools: a name never leads out of
    /// the folder.
    @Test func namesAreNeverPaths() throws {
        let store = PictureStore(directory: URL(fileURLWithPath: "/tmp/backgrounds"))
        for bad in ["../notes.json", "/etc/hosts", "0123456789abcdef.png", "0123456789ABCDEF.jpg",
                    "../0123456789abcdef.jpg", "", ".jpg", "0123456789abcde.jpg"] {
            #expect(store.url(for: bad) == nil, "\(bad)")
        }
        #expect(store.url(for: "0123456789abcdef.jpg")?.path == "/tmp/backgrounds/0123456789abcdef.jpg")
    }
}

@Suite struct PictureReadabilityTests {

    /// Title, open count, body text and an open checkbox keep their bounds
    /// on the bright, the dark, the busy and the print picture, as stored
    /// and as shown (softened).
    @Test func textStaysReadableOnEveryPicture() {
        for picture in TestPicture.allCases {
            for image in [picture.image, PictureStore.preparedForDisplay(picture.image)] {
                let pixels = PictureReadability.pixels(of: image)
                let veil = PictureReadability.veil(for: pixels)
                let worst = PictureReadability.worst(on: pixels, veil: veil)
                #expect(worst.title >= 3.9 && worst.count >= 3.9, "\(picture) \(worst)")
                #expect(worst.body >= 7, "\(picture) \(worst)")
                #expect(worst.box >= 3, "\(picture) \(worst)")
            }
        }
    }

    /// Measured on a grid four times finer than the one the veil is chosen
    /// on, the shown picture still keeps every bound.
    @Test func boundsHoldOnAFinerGrid() {
        for picture in TestPicture.allCases {
            let shown = PictureStore.preparedForDisplay(picture.image)
            let veil = PictureReadability.veil(for: PictureReadability.pixels(of: shown))
            let fine = PictureReadability.worst(on: PictureReadability.pixels(of: shown, side: 192), veil: veil)
            #expect(fine.isReadable, "\(picture) veil \(veil) \(fine)")
        }
    }

    /// The veil is no stronger than needed: a bright picture keeps most of
    /// its colour, a dark one gets what the frosted sheet gets.
    @Test func theVeilFollowsThePicture() {
        func veil(_ p: TestPicture) -> Double {
            PictureReadability.veil(for: PictureReadability.pixels(of: PictureStore.preparedForDisplay(p.image)))
        }
        #expect(veil(.bright) <= 0.45)
        #expect(veil(.dark) >= 0.7 && veil(.dark) <= 0.9)
        #expect(veil(.bright) < veil(.text) && veil(.text) <= veil(.dark))
        let white = [RGBA](repeating: RGBA(r: 1, g: 1, b: 1, a: 1), count: 16)
        #expect(PictureReadability.veil(for: white) == PictureReadability.minimumVeil)
    }

    @Test func theVeilIsTheLightestThatWorks() {
        for picture in TestPicture.allCases {
            let pixels = PictureReadability.pixels(of: picture.image)
            let veil = PictureReadability.veil(for: pixels)
            guard veil > PictureReadability.minimumVeil else { continue }
            #expect(!PictureReadability.worst(on: pixels, veil: veil - 0.01).isReadable, "\(picture)")
        }
    }

    /// Even pure black is made readable, by a veil short of plain white.
    @Test func blackIsCovered() {
        let black = [RGBA](repeating: RGBA(r: 0, g: 0, b: 0, a: 1), count: 16)
        let veil = PictureReadability.veil(for: black)
        #expect(veil < 1 && PictureReadability.worst(on: black, veil: veil).isReadable)
    }

    @Test func blendingMatchesTheScreen() {
        let half = RGBA(r: 1, g: 1, b: 1, a: 0.5).over(RGBA(r: 0, g: 0.2, b: 0.4, a: 1))
        #expect(abs(half.r - 0.5) < 1e-9 && abs(half.g - 0.6) < 1e-9 && abs(half.b - 0.7) < 1e-9 && half.a == 1)
    }
}

@Suite struct NotePictureDataTests {

    /// The fields an earlier build decodes (it ignores keys it does not
    /// know, as `Codable` does).
    struct EarlierNoteData: Decodable {
        var id: String
        var rtfBase64: String
        var x, y, width, height: Double
        var background: RGBA
        var opacity: Double
        var barCollapsed: Bool?
        var decorations: [DecorationData]?
        var docked: Bool?
        var dockEdge: String?
        var text: String?
    }

    @Test func noPictureWritesExactlyWhatEarlierBuildsWrote() throws {
        let plain = sampleNote("A")
        let json = String(decoding: try NoteStore.encode([plain]), as: UTF8.self)
        #expect(!json.contains("backgroundImage"))
        var withPicture = plain
        withPicture.backgroundImage = "0123456789abcdef.jpg"
        #expect(String(decoding: try NoteStore.encode([withPicture]), as: UTF8.self).contains("\"backgroundImage\" : \"0123456789abcdef.jpg\""))
        withPicture.backgroundImage = nil
        #expect(try NoteStore.encode([withPicture]) == NoteStore.encode([plain]))
    }

    @Test func earlierBuildsReadNotesWithPictures() throws {
        var note = sampleNote("A")
        note.backgroundImage = "0123456789abcdef.jpg"
        let data = try NoteStore.encode([note, sampleNote("B")])
        let earlier = try JSONDecoder().decode([EarlierNoteData].self, from: data)
        #expect(earlier.map(\.id) == ["A", "B"])
        #expect(earlier[0].rtfBase64 == note.rtfBase64 && earlier[0].width == note.width)
    }

    @Test func legacyFilesHaveNoPicture() throws {
        let notes = try JSONDecoder().decode([NoteData].self, from: Data(legacyNotesJSON.utf8))
        #expect(notes.allSatisfy { $0.backgroundImage == nil })
    }

    /// Another tool rewrites the note's text the documented way (new
    /// `text`, empty `rtfBase64`): the picture is still on the note.
    @Test func outsideTextEditsKeepThePicture() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        var note = sampleNote("A")
        note.backgroundImage = "0123456789abcdef.jpg"
        try store.save([note, sampleNote("B")])
        var list = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        list[0]["text"] = "外部改写\n☐ 新事项"
        list[0]["rtfBase64"] = ""
        Thread.sleep(forTimeInterval: 0.02)
        try JSONSerialization.data(withJSONObject: list).write(to: url, options: .atomic)
        guard case .notes(let incoming) = store.checkForExternalChange() else {
            Issue.record("outside edit not seen"); return
        }
        #expect(incoming[0].backgroundImage == "0123456789abcdef.jpg" && incoming[0].text == "外部改写\n☐ 新事项")
        #expect(incoming[1].backgroundImage == nil)
    }

    // MARK: - 浓淡 (veil set by hand)

    @Test func untouchedNotesShowTheAutomaticVeil() {
        #expect(PictureReadability.shownVeil(automatic: 0.62, chosen: nil) == 0.62)
        #expect(PictureReadability.shownVeil(automatic: 0.62, chosen: .nan) == 0.62)
        #expect(PictureReadability.shownVeil(automatic: 0.62, chosen: 0.3) == 0.3)
        // Kept in range, whatever a file says.
        #expect(PictureReadability.shownVeil(automatic: 0.62, chosen: -1) == 0)
        #expect(PictureReadability.shownVeil(automatic: 0.62, chosen: 2) == 0.95)
    }

    @Test func veilRoundTripsAndIsOptional() throws {
        var note = sampleNote("A")
        note.backgroundImage = "0123456789abcdef.jpg"
        let auto = String(decoding: try NoteStore.encode([note]), as: UTF8.self)
        #expect(!auto.contains("backgroundImageVeil"))
        note.backgroundImageVeil = 0.4
        let data = try NoteStore.encode([note])
        #expect(String(decoding: data, as: UTF8.self).contains("\"backgroundImageVeil\" : 0.4"))
        let back = try JSONDecoder().decode([NoteData].self, from: data)
        #expect(back == [note])
        // Earlier builds still read it; files without it decode as automatic.
        #expect(try JSONDecoder().decode([EarlierNoteData].self, from: data).map(\.id) == ["A"])
        #expect(try JSONDecoder().decode([NoteData].self, from: Data(legacyNotesJSON.utf8)).allSatisfy { $0.backgroundImageVeil == nil })
    }

    /// Another tool rewrites the text the documented way: the veil set by
    /// hand stays.
    @Test func outsideTextEditsKeepTheVeil() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        var note = sampleNote("A")
        note.backgroundImage = "0123456789abcdef.jpg"
        note.backgroundImageVeil = 0.35
        try store.save([note])
        var list = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        list[0]["text"] = "外部改写"
        list[0]["rtfBase64"] = ""
        Thread.sleep(forTimeInterval: 0.02)
        try JSONSerialization.data(withJSONObject: list).write(to: url, options: .atomic)
        guard case .notes(let incoming) = store.checkForExternalChange() else {
            Issue.record("outside edit not seen"); return
        }
        #expect(incoming[0].backgroundImageVeil == 0.35)
    }
}
