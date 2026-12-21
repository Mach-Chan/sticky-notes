import AppKit
import StickyNotesCore

/// Where notes on one display can dock: its visible area (menu bar and Dock
/// excluded) and the edges another display sits behind.
struct DockArea {
    let visible: NSRect
    let blocked: Set<DockEdge>

    /// The display `rect` is (mostly) on.
    init?(for rect: NSRect) {
        guard let best = Self.screen(for: rect) else { return nil }
        visible = best.visibleFrame
        blocked = StackLayout.blockedEdges(of: best.frame, among: NSScreen.screens.map(\.frame))
    }

    /// The display `rect` is (mostly) on, or the main one when it is on none.
    static func screen(for rect: NSRect) -> NSScreen? {
        let screens = NSScreen.screens
        guard let screen = screens.max(by: { overlap($0.frame, rect) < overlap($1.frame, rect) }) else { return nil }
        return overlap(screen.frame, rect) > 0 ? screen : (NSScreen.main ?? screen)
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }

    /// The edge a note at `frame` docks to, if any.
    func edge(for frame: NSRect) -> DockEdge? {
        StackLayout.dockEdge(for: frame, in: visible, excluding: blocked)
    }
}

// Docking at a screen edge: the note rolls up like a shutter into a thin
// strip along that edge (under the menu bar, beside the Dock, or at either
// side), and rolls back out on hover. Stacked notes dock together; the top
// sheet (the "leader") owns the visible strip.
extension NoteWindowController {

    private var dockArea: DockArea? {
        window.flatMap { DockArea(for: $0.frame) }
    }

    /// The edge this note currently touches, where it would dock.
    var touchedDockEdge: DockEdge? {
        guard let window, let area = dockArea else { return nil }
        return area.edge(for: window.frame)
    }

    /// True while this note owns the visible dock strip for its stack.
    var isStripVisible: Bool { shutterWindow?.isVisible == true }

    /// Sit flush against `edge` and roll up shortly.
    func dock(to edge: DockEdge) {
        guard let window, let area = dockArea else { return }
        let moved = edge != dockEdge
        dockEdge = edge
        window.setFrame(StackLayout.dockedFrame(window.frame, edge: edge, in: area.visible), display: true)
        if !isDocked || moved {
            isDocked = true
            persistSoon()
        }
        scheduleCollapse(after: 0.7)
    }

    func undock() {
        guard isDocked else { return }
        isDocked = false
        collapseTimer?.invalidate()
        persistSoon()
    }

    /// Launch path for a note saved as docked: go straight to the strip (or,
    /// for sheets under the stack's leader, stay tucked away) without ever
    /// flashing the full note on screen.
    func restoreDocked(showStrip: Bool, sheetCount: Int) {
        guard let window, let area = dockArea else { return }
        isDocked = true
        window.setFrame(StackLayout.dockedFrame(window.frame, edge: dockEdge, in: area.visible), display: false)
        window.makeFirstResponder(textView)
        guard showStrip else { return }
        let (shutter, view) = makeShutterIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        prepareShutter(view, sheetCount: sheetCount)
        shutter.alphaValue = CGFloat(opacity)
        shutter.setFrame(stripFrame(for: window.frame, in: area), display: true)
        shutter.orderFront(nil)
    }

    /// Keeps a rolled-up strip in step with content changed while it was up.
    func refreshStrip() {
        guard isStripVisible, !isAnimatingDock, let view = shutterView else { return }
        view.title = Checklist.title(of: plainText)
        view.image = snapshotImage()
    }

    private func stripFrame(for full: NSRect, in area: DockArea) -> NSRect {
        let count = shutterView?.sheetCount ?? 1
        let length = ShutterView.preferredLength(title: Checklist.title(of: plainText), count: count, edge: dockEdge)
        return StackLayout.stripFrame(for: full, edge: dockEdge, in: area.visible,
                                      thickness: Look.stripThickness, length: length)
    }

    private func prepareShutter(_ view: ShutterView, sheetCount: Int) {
        view.image = snapshotImage()
        view.edge = dockEdge
        view.fullFrame = window?.frame ?? .zero
        view.family = Palette.family(of: backgroundColor)
        view.title = Checklist.title(of: plainText)
        view.sheetCount = sheetCount
    }

    private func makeShutterIfNeeded() -> (NSWindow, ShutterView) {
        if let w = shutterWindow, let v = shutterView { return (w, v) }
        let full = window?.frame ?? .zero
        let sw = NSWindow(contentRect: full, styleMask: [.borderless], backing: .buffered, defer: false)
        sw.isOpaque = false
        sw.backgroundColor = .clear
        sw.hasShadow = true
        sw.level = window?.level ?? .floating
        sw.collectionBehavior = window?.collectionBehavior ?? []
        sw.isReleasedWhenClosed = false
        sw.appearance = Self.paperAppearance
        let view = ShutterView(frame: NSRect(origin: .zero, size: full.size))
        view.controller = self
        view.autoresizingMask = [.width, .height]
        sw.contentView = view
        shutterWindow = sw
        shutterView = view
        return (sw, view)
    }

    func scheduleCollapse(after delay: TimeInterval) {
        collapseTimer?.invalidate()
        collapseTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.collapseIfAppropriate()
        }
    }

    /// Collapse unless the user is still interacting with the note.
    /// "Interacting" = mouse over it, typed within the last 8 seconds, page
    /// curled, or its palette open — merely holding key-window focus must NOT
    /// block collapse, or the last note touched would stay out forever.
    private func collapseIfAppropriate() {
        guard isDocked, !isSpread, let window, window.isVisible else { return }
        let typingRecently = CACurrentMediaTime() - lastEditAt < 8
        if typingRecently || NSMouseInRect(NSEvent.mouseLocation, window.frame, false)
            || curl?.isCurled == true || palettePopover?.isShown == true || isStackDragging {
            scheduleCollapse(after: 0.8)   // check again shortly
            return
        }
        collapseToTab()
    }

    /// Docked but visible with no pending collapse (e.g. its group broke up):
    /// put it back on the collapse schedule.
    func ensureCollapseScheduled() {
        guard isDocked, !isSpread, window?.isVisible == true,
              collapseTimer?.isValid != true, !isAnimatingDock else { return }
        scheduleCollapse(after: 0.7)
    }

    /// Roll the note into its edge like a shutter door: swap in a snapshot
    /// window, then shrink it toward the edge until only the strip remains.
    func collapseToTab() {
        guard isDocked, !isSpread, !isAnimatingDock, !isTearingOff, let window, let area = dockArea else { return }
        // If another sheet in this stack already collapsed with a strip,
        // tuck behind it instead of showing a second strip.
        if coordinator?.hasStripLeader(besides: self) == true {
            collapseAsPartner()
            return
        }
        // Only the stack's top sheet rolls up; it takes the others along.
        if let leader = coordinator?.dockLeader(of: self), leader !== self {
            collapseTimer?.invalidate()
            leader.ensureCollapseScheduled()
            return
        }
        let full = window.frame
        let (shutter, view) = makeShutterIfNeeded()

        // Hand the stage over cleanly: stop any curl animation, flatten the
        // page, and hide the flap overlay before the shutter snapshot.
        curl?.flattenImmediately()
        palettePopover?.close()

        prepareShutter(view, sheetCount: coordinator?.stackMembers(of: self).count ?? 1)
        shutter.alphaValue = CGFloat(opacity)
        shutter.setFrame(full, display: true)
        shutter.orderFront(nil)
        window.orderOut(nil)      // seamless swap: snapshot looks identical
        coordinator?.collapsePartners(of: self)   // stacked sheets tuck along

        isAnimatingDock = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shutter.animator().setFrame(stripFrame(for: full, in: area), display: true)
        }, completionHandler: { [weak self] in
            self?.isAnimatingDock = false
        })
    }

    /// Roll the shutter back out, then swap the real note window back in.
    func expandFromDock(makeKey: Bool = false, collapseAfter: TimeInterval = 1.2,
                        shake: Bool = false) {
        guard isDocked, !isAnimatingDock, let window,
              let shutter = shutterWindow, shutter.isVisible, let area = dockArea else { return }
        let full = StackLayout.dockedFrame(window.frame, edge: dockEdge, in: area.visible)

        isAnimatingDock = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.30
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shutter.animator().setFrame(full, display: true)
        }, completionHandler: { [weak self] in
            guard let self else { return }
            window.setFrame(full, display: true)
            if makeKey {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFront(nil)
            }
            shutter.orderOut(nil)
            self.coordinator?.expandPartners(of: self)   // stack comes out too
            self.isAnimatingDock = false
            if shake { self.shakeWindow() }
            self.scheduleCollapse(after: collapseAfter)
        })
    }

    /// Scheduled reminder (12:00 / 18:00): docked notes roll out on their own,
    /// give a little attention shake, and stay out for a few minutes.
    func remindExpand() {
        guard isDocked, isStripVisible, let window, !window.isVisible else { return }
        expandFromDock(collapseAfter: 300, shake: true)
    }

    /// A gentle decaying wiggle along the docked edge to catch the eye.
    private func shakeWindow() {
        guard let window else { return }
        let origin = window.frame.origin
        let along = dockEdge.runsHorizontally
        let t0 = CACurrentMediaTime()
        let duration = 0.55
        shakeTimer?.invalidate()
        // Weakly capture so a note torn off mid-shake can deallocate, and the
        // timer stops touching a window that's on its way out.
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak window] timer in
            guard self != nil, let window else { timer.invalidate(); return }
            let t = (CACurrentMediaTime() - t0) / duration
            if t >= 1 {
                timer.invalidate()
                window.setFrameOrigin(origin)
                return
            }
            let decay = 1 - CGFloat(t)
            let d = sin(CGFloat(t) * .pi * 7) * 9 * decay
            window.setFrameOrigin(along ? NSPoint(x: origin.x + d, y: origin.y)
                                        : NSPoint(x: origin.x, y: origin.y + d))
        }
        shakeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Move a docked note (and its strip) onto the display `frame` lies on,
    /// at the same edge — used when its display went away.
    func relocateDocked(to frame: NSRect) {
        guard let window, let area = DockArea(for: frame) else { return }
        window.setFrame(StackLayout.dockedFrame(frame, edge: dockEdge, in: area.visible), display: false)
        if let shutter = shutterWindow, shutter.isVisible, !isAnimatingDock {
            shutter.setFrame(stripFrame(for: window.frame, in: area), display: true)
        }
    }

    // MARK: - Group docking (stacked notes tuck away together)

    /// Dock quietly as part of a stack: no strip of its own — the stack's
    /// leader owns the strip and drives collapse/expand for the group.
    func dockAsPartner(to edge: DockEdge) {
        guard let window, let area = dockArea else { return }
        let moved = edge != dockEdge
        dockEdge = edge
        window.setFrame(StackLayout.dockedFrame(window.frame, edge: edge, in: area.visible), display: true)
        if !isDocked || moved {
            isDocked = true
            persistSoon()
        }
        collapseTimer?.invalidate()
    }

    func collapseAsPartner() {
        guard isDocked else { return }
        collapseTimer?.invalidate()
        shutterWindow?.orderOut(nil)
        window?.orderOut(nil)
    }

    func expandAsPartner(below upper: NSWindow) {
        guard isDocked, let window, let area = dockArea else { return }
        var f = window.frame
        f.origin = upper.frame.origin
        window.setFrame(StackLayout.dockedFrame(f, edge: dockEdge, in: area.visible), display: true)
        window.order(.below, relativeTo: upper.windowNumber)
        collapseTimer?.invalidate()
    }
}
