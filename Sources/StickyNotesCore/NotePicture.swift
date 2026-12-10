import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The pictures notes use as their background, kept in `backgrounds/` next
/// to `notes.json`. A picture is copied in when it is picked (scaled down,
/// flattened onto white, JPEG), so moving or deleting the original never
/// takes it off the note. Files are named after their content: the same
/// picture picked twice is stored once.
public final class PictureStore {
    public static let folderName = "backgrounds"
    /// Long side of a stored picture, in pixels: sharp on a large note on a
    /// Retina screen, small enough to keep the folder and memory modest.
    public static let maxPixelSize = 1600
    public static let jpegQuality = 0.85

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public convenience init(dataDirectory: URL) {
        self.init(directory: dataDirectory.appendingPathComponent(Self.folderName, isDirectory: true))
    }

    public enum ImportError: Error, Equatable {
        case unreadable
        case cannotWrite
    }

    /// Copies the picture at `source` into the folder and returns the file
    /// name to store with the note.
    public func importPicture(from source: URL) throws -> String {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw ImportError.unreadable }
        // Decodes only what the scaled copy needs, also for huge originals,
        // and applies the EXIF orientation.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let flat = Self.flattened(scaled),
              let data = Self.jpeg(flat) else { throw ImportError.unreadable }
        let digest = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let name = "\(digest).jpg"
        let target = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: target.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
            } catch {
                throw ImportError.cannotWrite
            }
        }
        return name
    }

    /// Where a stored name lives, or nil for a name that is not one of ours
    /// (notes.json may be written by other tools: never follow a path).
    public func url(for name: String) -> URL? {
        guard Self.isPictureName(name) else { return nil }
        return directory.appendingPathComponent(name)
    }

    public func image(named name: String) -> CGImage? {
        guard let url = url(for: name),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Deletes the stored pictures no note uses any more. Returns their names.
    @discardableResult
    public func removeUnused(keeping used: Set<String>) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var removed: [String] = []
        for name in names.sorted() where Self.isPictureName(name) && !used.contains(name) {
            if (try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))) != nil {
                removed.append(name)
            }
        }
        return removed
    }

    /// Only names this store writes: 16 hex digits + ".jpg".
    public static func isPictureName(_ name: String) -> Bool {
        guard name.hasSuffix(".jpg") else { return false }
        let stem = name.dropLast(4)
        return stem.count == 16 && stem.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// The picture as a note shows it: softened a little, so fine detail
    /// (small print, foliage) does not compete with the note's own text.
    public static func preparedForDisplay(_ image: CGImage) -> CGImage {
        let radius = max(1, Double(max(image.width, image.height)) / 500)
        let input = CIImage(cgImage: image)
        guard let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(),
                                                                      kCIInputRadiusKey: radius]),
              let output = blur.outputImage,
              let cg = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
                .createCGImage(output, from: input.extent) else { return image }
        return cg
    }

    // MARK: Encoding

    static func flattened(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// Keeps text readable on a picture: a white veil laid over it, as strong
/// as the picture needs and no stronger.
///
/// The veil is chosen so that, at the darkest spot of the picture, every
/// colour family's title and open count reach `titleMinimum` (the bound the
/// darkest frosted sheet is held to), body text `bodyMinimum` and an open
/// checkbox `boxMinimum` (WCAG non-text contrast). The whole picture is
/// measured, not only the part a note shows, so the veil holds however the
/// note is sized.
public enum PictureReadability {
    /// Side of the grid the picture is measured on: each cell averages a
    /// patch about the size of a word.
    public static let analysisSide = 96
    /// Even a bright, calm picture gets this much veil.
    public static let minimumVeil = 0.25

    public static let titleMinimum = 3.9
    public static let bodyMinimum = 7.0
    public static let boxMinimum = 3.0

    /// Body text (`Look.ink`).
    public static let bodyInk = RGBA(hex: 0x1D1D1F)
    /// An open checkbox's ring on a picture (a shade darker than on glass).
    public static let boxStroke = RGBA(hex: 0x6E6E73)
    /// The open count on a picture: the full title ink (on glass it is
    /// drawn at 85%).
    public static let countOpacity = 1.0
    /// The note's colour washed over the sheet.
    public static let accentTint = 0.05

    /// The picture averaged onto the analysis grid (sRGB).
    public static func pixels(of image: CGImage, side: Int = analysisSide) -> [RGBA] {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let raw = ctx.data else { return [] }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = raw.bindMemory(to: UInt8.self, capacity: side * side * 4)
        return (0..<(side * side)).map { i in
            RGBA(r: Double(bytes[i * 4]) / 255, g: Double(bytes[i * 4 + 1]) / 255,
                 b: Double(bytes[i * 4 + 2]) / 255, a: 1)
        }
    }

    /// The sheet over one picture spot: veil, then the colour's faint wash.
    public static func sheet(_ p: RGBA, veil: Double, accent: RGBA) -> RGBA {
        let veiled = RGBA(r: 1, g: 1, b: 1, a: veil).over(p)
        return RGBA(r: accent.r, g: accent.g, b: accent.b, a: accentTint).over(veiled)
    }

    /// The lowest contrast each element gets anywhere on the picture, over
    /// every colour family.
    public struct Worst: Equatable, Sendable {
        public var title: Double
        public var count: Double
        public var body: Double
        public var box: Double

        public var isReadable: Bool {
            title >= titleMinimum && count >= titleMinimum && body >= bodyMinimum && box >= boxMinimum
        }
    }

    public static func worst(on pixels: [RGBA], veil: Double) -> Worst {
        var w = Worst(title: .infinity, count: .infinity, body: .infinity, box: .infinity)
        for family in ColorFamily.allCases {
            let ink = family.titleInk
            let countInk = RGBA(r: ink.r, g: ink.g, b: ink.b, a: countOpacity)
            for p in pixels {
                let bg = sheet(p, veil: veil, accent: family.accent)
                w.title = min(w.title, ink.contrast(with: bg))
                w.count = min(w.count, countInk.over(bg).contrast(with: bg))
                w.body = min(w.body, bodyInk.contrast(with: bg))
                w.box = min(w.box, boxStroke.contrast(with: bg))
            }
        }
        return w
    }

    /// The lightest veil (in hundredths, at least `minimumVeil`) under which
    /// everything stays readable.
    /// The veils a note can be set to by hand: from none at all to almost
    /// white. Below the automatic veil the text may get hard to read; that
    /// is the note's own choice.
    public static let chosenVeilRange: ClosedRange<Double> = 0...0.95

    /// The veil a picture is shown under: the note's own choice (kept in
    /// range), or else the automatic one.
    public static func shownVeil(automatic: Double, chosen: Double?) -> Double {
        guard let chosen, chosen.isFinite else { return automatic }
        return min(max(chosen, chosenVeilRange.lowerBound), chosenVeilRange.upperBound)
    }

    public static func veil(for pixels: [RGBA]) -> Double {
        guard !pixels.isEmpty else { return minimumVeil }
        var lo = Int((minimumVeil * 100).rounded(.up)), hi = 100
        if worst(on: pixels, veil: Double(lo) / 100).isReadable { return Double(lo) / 100 }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if worst(on: pixels, veil: Double(mid) / 100).isReadable { hi = mid } else { lo = mid }
        }
        return Double(hi) / 100
    }

    // MARK: Controls

    /// The note's controls on a picture (toolbar icons, close, plus, stack
    /// count, resize grip): darker than their grey on glass, which matches
    /// the luminance of a mid-tone picture under a light veil and vanishes
    /// there.
    public static let controlInk = RGBA(hex: 0x3A3A3C)
    /// What a control drawn in full gets against the sheet under it (WCAG
    /// non-text contrast; on glass over a dark desk the grey gets about the
    /// same).
    public static let controlMinimum = 3.0

    /// The lowest contrast `controlInk` gets anywhere on the picture under
    /// `veil`, over every colour family.
    public static func worstControl(on pixels: [RGBA], veil: Double) -> Double {
        var worst = Double.infinity
        for family in ColorFamily.allCases {
            for p in pixels { worst = min(worst, controlInk.contrast(with: sheet(p, veil: veil, accent: family.accent))) }
        }
        return worst
    }

    /// The lightest veil (in hundredths) under which the controls read
    /// anywhere on the picture. The strip under the header and the one
    /// under the toolbar are never veiled less than this (`padOpacity`), so
    /// the controls hold however lightly the rest of the picture is veiled.
    /// It is never above the automatic veil (`controlInk` is lighter than
    /// body text and needs less), so at the automatic veil there is no pad.
    public static func controlVeil(for pixels: [RGBA]) -> Double {
        guard !pixels.isEmpty, worstControl(on: pixels, veil: 0) < controlMinimum else { return 0 }
        var lo = 0, hi = 100
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if worstControl(on: pixels, veil: Double(mid) / 100) >= controlMinimum { hi = mid } else { lo = mid }
        }
        return Double(hi) / 100
    }

    /// The white laid over the veiled picture under the controls so that,
    /// there, the picture shows under `controlVeil` at least: none when the
    /// note's own veil is already that strong.
    public static func padOpacity(veil: Double, controlVeil: Double) -> Double {
        guard controlVeil > veil, veil < 1 else { return 0 }
        return (controlVeil - veil) / (1 - veil)
    }
}

extension RGBA {
    /// This colour (with its alpha) laid over an opaque `background`,
    /// blended in sRGB as the screen does.
    public func over(_ background: RGBA) -> RGBA {
        RGBA(r: r * a + background.r * (1 - a), g: g * a + background.g * (1 - a),
             b: b * a + background.b * (1 - a), a: 1)
    }
}
