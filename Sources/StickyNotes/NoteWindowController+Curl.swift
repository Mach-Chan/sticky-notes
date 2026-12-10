import AppKit
import StickyNotesCore

// Page curl (reading-app style), tearing off, and archiving.
extension NoteWindowController {

    /// Dragging the corner past this share of the sheet's diagonal tears it off.
    static let tearThreshold: CGFloat = 0.42

    private var noteDiagonal: CGFloat {
        hypot(sheetView.bounds.width, sheetView.bounds.height)
    }

    /// The curl may only run when the sheet itself is on stage — never
    /// while the dock shutter is animating or the note is tucked away.
    private var curlAllowed: Bool {
        !isAnimatingDock && !isTearingOff && (window?.isVisible ?? false)
    }

    func curlHint(_ on: Bool) {
        guard curlAllowed else { return }
        curl.animate(to: on ? 44 : 0, direction: CurlGeometry.diagonal, duration: 0.18)
    }

    /// Follow the mouse during a corner drag: the grabbed corner tracks the
    /// pointer and the fold line sits halfway between it and the corner.
    func curlFollow(pointInWindow p: NSPoint) {
        guard curlAllowed else { return }
        curl.cancelAnimation()
        // Measured from the paper's corner (a stacked sheet's paper sits a
        // little up from the window's).
        let paper = sheetView.paperRect
        let local = sheetView.convert(p, from: nil)
        let drag = CurlGeometry.drag(to: NSPoint(x: local.x - paper.minX, y: local.y - paper.minY), size: paper.size)
        curl.apply(distance: drag.distance, direction: drag.direction)
        curlProgress = drag.progress
    }

    func curlRelease() {
        guard curlAllowed else { curlProgress = 0; return }
        if curlProgress > Self.tearThreshold {
            tearOff()
        } else {
            curl.animate(to: 0, direction: CurlGeometry.diagonal, duration: 0.25)
        }
        curlProgress = 0
    }

    /// Archive the note, curl it fully away, then delete it.
    func tearOff() {
        guard !isTearingOff, let window, coordinator?.isTerminating != true else { return }
        archiveIfWorthKeeping()
        isTearingOff = true
        palettePopover?.close()
        curl.animate(to: noteDiagonal * 1.1, duration: 0.3) { [weak self] in
            guard let self else { return }
            self.coordinator?.deleteNote(self)
            window.close()
        }
    }

    /// A freshly stuck-on sheet un-curls into place.
    func animateIn() {
        sheetView.layoutSubtreeIfNeeded()
        curl.apply(distance: noteDiagonal, direction: CurlGeometry.diagonal)
        curl.animate(to: 0, duration: 0.5)
    }

    @objc func closeNoteAction(_ sender: Any?) { tearOff() }

    // MARK: - Snapshot & archive

    /// The sheet drawn flat (`cacheDisplay` draws views, not the curl's
    /// layer mask), without disturbing a curl in progress.
    func snapshotImage() -> NSImage? {
        guard let sheetView else { return nil }
        sheetView.layoutSubtreeIfNeeded()
        let bounds = sheetView.bounds
        guard let rep = sheetView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        sheetView.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        guard let flat = sheetView.bitmapImageRepForCachingDisplay(in: bounds),
              let context = NSGraphicsContext(bitmapImageRep: flat) else { return image }
        // The frosted material does not render into a snapshot: lay the
        // sheet on an opaque stand-in for it.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(origin: .zero, size: bounds.size))
        NSColor(white: 0.86, alpha: 1).setFill()
        Look.sheetPath(in: sheetView.paperRect).fill()
        rep.draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()
        let opaque = NSImage(size: bounds.size)
        opaque.addRepresentation(flat)
        return opaque
    }

    private func pngData() -> Data? {
        guard let image = snapshotImage(),
              let rep = image.representations.first as? NSBitmapImageRep else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func archiveIfWorthKeeping() {
        guard !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        coordinator?.archive(png: pngData(), text: plainText, from: self)
    }

    @objc func archiveNoteAction(_ sender: Any?) {
        if coordinator?.archive(png: pngData(), text: plainText, from: self) == true {
            showToast("已归档")
        }
    }
}
