import AppKit
import StickyNotesCore

/// The visible sheet of a note: frosted material (`NSVisualEffectView`)
/// and `GlassTintView` laid over the paper, the note's controls on top.
/// While the corner is lifted, the curl masks the sheet's layer to the part
/// still lying flat, so the peeled corner genuinely reveals whatever is
/// behind the window.
final class SheetView: NSView {
    weak var controller: NoteWindowController?
    /// Sheets lying under this one in its stack: they peek out at the
    /// bottom like a pad.
    var sheetsBelow = 0 { didSet { needsLayout = true } }

    /// Pad edges: each sheet sits a little higher than the one under it.
    static let padStep: CGFloat = 4
    static let padMaxDepth = 3

    /// Where this sheet's paper lies within the window. The top sheet of a
    /// stack is the shortest, so the ones under it show at the bottom.
    var paperRect: NSRect {
        guard sheetsBelow > 0 else { return bounds }
        let lift = CGFloat(min(sheetsBelow, Self.padMaxDepth)) * Self.padStep
        return NSRect(x: bounds.minX, y: bounds.minY + lift, width: bounds.width, height: bounds.height - lift)
    }

    /// The glass follows the paper.
    override func layout() {
        super.layout()
        for v in subviews where v is NSVisualEffectView || v is GlassTintView { v.frame = paperRect }
    }

    // Quiet chrome: tell the note when the pointer comes and goes.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { controller?.setChromeVisible(true) }
    override func mouseExited(with event: NSEvent) { controller?.setChromeVisible(false) }
}

/// The paper over the frosted material: a white wash (`Look.wash`) so text
/// reads over anything behind, a faint wash of the note's colour and one
/// hairline round the edge (`SheetEdge`).
///
/// A note with a background picture shows the picture instead of the
/// frosted material: cropped to fill the paper, under a white veil as
/// strong as that picture needs (`PictureReadability`). Under the header
/// and the toolbar the veil is never lighter than `controlVeil`, so the
/// controls read however lightly the note's picture is veiled.
final class GlassTintView: NSView {
    var accent: NSColor = .clear { didSet { needsDisplay = true } }
    var picture: NSImage? { didSet { needsDisplay = true } }
    var veil: CGFloat = 0 { didSet { needsDisplay = true } }
    var controlVeil: CGFloat = 0 { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let outline = Look.sheetPath(in: bounds)
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            let scale = max(bounds.width / picture.size.width, bounds.height / picture.size.height)
            let size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
            picture.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                    width: size.width, height: size.height),
                         from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(veil).setFill()
            outline.fill()
            drawControlPads(PictureReadability.padOpacity(veil: Double(veil), controlVeil: Double(controlVeil)), in: outline)
        } else {
            NSColor.white.withAlphaComponent(Look.wash).setFill()
            outline.fill()
        }
        accent.withAlphaComponent(0.05).setFill()
        outline.fill()
        Look.edgeInk.setStroke()
        Look.edgePath(in: bounds).stroke()
    }

    /// White at `opacity` under the header and the toolbar, fading out
    /// toward the text.
    private func drawControlPads(_ opacity: Double, in outline: NSBezierPath) {
        guard opacity > 0.001 else { return }
        let pad = NSColor.white.withAlphaComponent(CGFloat(opacity))
        guard let fade = NSGradient(starting: pad, ending: pad.withAlphaComponent(0)) else { return }
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        pad.setFill()
        let bottom = min(Look.controlBandBottom, bounds.height / 2)
        let top = min(Look.controlBandTop, bounds.height / 2)
        NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bottom).fill()
        NSRect(x: bounds.minX, y: bounds.maxY - top, width: bounds.width, height: top).fill()
        fade.draw(in: NSRect(x: bounds.minX, y: bounds.minY + bottom, width: bounds.width, height: Look.controlBandFade), angle: 90)
        fade.draw(in: NSRect(x: bounds.minX, y: bounds.maxY - top - Look.controlBandFade, width: bounds.width,
                             height: Look.controlBandFade), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Transparent overlay that draws the folded-over flap (the backside of the
/// page) with a soft shadow. Never intercepts mouse events.
final class FlapView: NSView {
    var flapPath: NSBezierPath? { didSet { needsDisplay = true } }
    var backsideColor: NSColor = Look.backside { didSet { needsDisplay = true } }
    /// Direction (degrees) from the fold line toward the lifted tip; the
    /// backside is shaded darker at the crease and brighter toward the tip.
    var foldAngleDegrees: CGFloat = 45 { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let path = flapPath, !path.isEmpty else { return }

        // Drop shadow cast by the lifted paper.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 2, height: -2)
        shadow.set()
        backsideColor.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Paper shading: dark crease at the fold, catching light at the tip.
        let crease = backsideColor.blended(withFraction: 0.16, of: .black) ?? backsideColor
        let tip = backsideColor.blended(withFraction: 0.35, of: .white) ?? backsideColor
        NSGradient(colors: [crease, backsideColor, tip],
                   atLocations: [0.0, 0.35, 1.0],
                   colorSpace: .sRGB)?
            .draw(in: path, angle: foldAngleDegrees)

        NSColor.black.withAlphaComponent(0.10).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// Drives the 2-D page curl (geometry in `CurlGeometry`, on the sheet's
/// paper with its rounded corners) and feeds the resulting shapes to
/// `SheetView` (as a layer mask) and `FlapView`.
///
/// The flap lives in its own small transparent window so it can hang past
/// the sheet's edges. That window is NOT a child window (child auto-follow
/// drifts after resizes): on every update it is re-framed around the flap
/// and ordered directly above the note.
final class CurlRenderer {
    private weak var sheet: SheetView?
    private weak var flap: FlapView?
    weak var flapWindow: NSWindow?
    private let maskLayer = CAShapeLayer()

    /// Room around the flap for its drop shadow.
    private let shadowMargin: CGFloat = 18

    private(set) var distance: CGFloat = 0
    private(set) var direction = CurlGeometry.diagonal
    /// Told when the corner comes up and when the page lies flat again.
    var onLift: ((Bool) -> Void)?
    private var lifted = false

    private var animTimer: Timer?

    init(sheet: SheetView, flap: FlapView) {
        self.sheet = sheet
        self.flap = flap
    }

    /// Re-apply the current curl (e.g. after a resize changed the bounds).
    func refresh() {
        apply(distance: distance, direction: direction)
    }

    /// Whether the page is currently lifted (interaction or animation).
    var isCurled: Bool { distance > 0.5 }
    var isAnimating: Bool { animTimer != nil }

    /// Cancel any in-flight curl animation and flatten the page instantly.
    func flattenImmediately() {
        animTimer?.invalidate()
        animTimer = nil
        apply(distance: 0, direction: CurlGeometry.diagonal)
    }

    func apply(distance d: CGFloat, direction u: CGVector) {
        guard let sheet, sheet.bounds.width > 1 else { return }
        distance = max(0, d)
        direction = u
        if isCurled != lifted {
            lifted = isCurled
            onLift?(lifted)
        }

        if distance < 0.5 {
            // Flat page: hide the overlay entirely.
            sheet.layer?.mask = nil
            flap?.flapPath = nil
            flapWindow?.orderOut(nil)
            sheet.window?.invalidateShadow()
            return
        }

        // Folded on the paper (a stacked sheet's paper sits a little up),
        // with its rounded corners; shapes in sheet coordinates.
        let paper = sheet.paperRect
        let shape = CurlGeometry.shape(size: paper.size, distance: distance, direction: u, radius: Look.radius)
        func place(_ pts: [CGPoint]) -> [CGPoint] { pts.map { CGPoint(x: $0.x + paper.minX, y: $0.y + paper.minY) } }
        let visible = place(shape.visible)

        // The sheet and everything on it (glass, text, bars) shows only
        // where the paper still lies flat.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = CGRect(origin: .zero, size: sheet.bounds.size)
        maskLayer.path = visible.count >= 3 ? Self.cgPath(visible) : CGMutablePath()
        sheet.layer?.mask = maskLayer
        CATransaction.commit()

        placeFlap(place(shape.flap), sheet: sheet, direction: u)
        sheet.window?.invalidateShadow()
    }

    private func placeFlap(_ flapPoints: [CGPoint], sheet: SheetView, direction u: CGVector) {
        guard let flap, let fw = flapWindow, let nw = sheet.window, flapPoints.count >= 3 else {
            flap?.flapPath = nil
            flapWindow?.orderOut(nil)
            return
        }
        // Sheet coordinates == window coordinates (the sheet fills the window).
        let local = CurlGeometry.bounds(flapPoints).insetBy(dx: -shadowMargin, dy: -shadowMargin).integral
        let desired = local.offsetBy(dx: nw.frame.minX, dy: nw.frame.minY)
        if fw.frame != desired { fw.setFrame(desired, display: false) }
        fw.order(.above, relativeTo: nw.windowNumber)
        // Derive the mapping from where the window server actually put the
        // overlay, in case it adjusted the frame.
        let offset = CGPoint(x: nw.frame.minX - fw.frame.minX, y: nw.frame.minY - fw.frame.minY)
        flap.foldAngleDegrees = atan2(u.dy, u.dx) * 180 / .pi
        flap.flapPath = Self.bezier(flapPoints.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) })
    }

    /// Ease the curl to a target distance (and optionally direction).
    func animate(to target: CGFloat, direction targetU: CGVector? = nil,
                 duration: TimeInterval = 0.25, completion: (() -> Void)? = nil) {
        animTimer?.invalidate()
        let startD = distance
        let startU = direction
        let endU = targetU ?? direction
        let t0 = CACurrentMediaTime()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1, (CACurrentMediaTime() - t0) / duration)
            let e = 1 - pow(1 - t, 3)   // ease-out cubic
            var ux = startU.dx + (endU.dx - startU.dx) * e
            var uy = startU.dy + (endU.dy - startU.dy) * e
            let len = max(0.0001, sqrt(ux * ux + uy * uy))
            ux /= len; uy /= len
            self.apply(distance: startD + (target - startD) * e,
                       direction: CGVector(dx: ux, dy: uy))
            if t >= 1 {
                timer.invalidate()
                self.animTimer = nil
                completion?()
            }
        }
        animTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func cancelAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    static func bezier(_ pts: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        pts.dropFirst().forEach { path.line(to: $0) }
        path.close()
        return path
    }

    static func cgPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        pts.dropFirst().forEach { path.addLine(to: $0) }
        path.closeSubpath()
        return path
    }
}
