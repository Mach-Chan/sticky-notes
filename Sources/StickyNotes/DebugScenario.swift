#if DEBUG
import AppKit
import CoreImage
import StickyNotesCore

/// Development-only scripted runs (never compiled into release builds).
///
/// `STICKYNOTES_SCENARIO=<name>` (always together with a sandbox
/// `STICKYNOTES_HOME`) launches the app out of sight and drives it: no Dock
/// icon, never active, every window kept under the desktop picture where it
/// can be neither seen nor clicked (`prepare`). Results are printed, or drawn
/// offscreen; nothing is ever read from the screen.
/// - `idle`: just run
/// - `quit-after:<seconds>`: quit through `NSApp.terminate` (the ⌘Q path)
/// - `selftest`: drive stacking, piling, docking, tear-off/restore, undo and
///   checklists through the real controllers and print `CHECK <name> ok|FAIL`
/// - `showcase`: walk through the main surfaces (overview over a plain, a
///   photo, a document and a code-editor backdrop; controls under the
///   pointer; curl; stack peek; palette; a strip rolled out) and render each
///   into `$STICKYNOTES_SHOTS`, printing `SAMPLE` margins of the open note
///   and of the stack's top sheet for contrast measurements
/// - `shot`: render the notes as they lie into `$STICKYNOTES_SHOTS`, then quit
/// - `spread`: on a notes file left fanned out by the earlier version, check
///   the stacks come back together, then spread a docked stack and one
///   docked nowhere and put them back every way there is (dimmed screen,
///   Esc, ⌥⌘S, 收回), take sheets out of the row (drag, tear, dock), and
///   render the docked stack before, spread and after into
///   `$STICKYNOTES_SHOTS`; quits when done
/// - `spread-shots`: on the same file, pile the two loners onto the docked
///   stack, then render it rolled up, spread (a sheet clicked) and put back
/// - `stack-size`: drop a small note (with a picture) onto a big one and
///   drag it out again, pile a big one onto a small stack by its header, and
///   pile onto a docked stack and drag out of it; check every stack's
///   sheets share one size, that a sheet dragged out takes back its own,
///   that the docked stack rolls into one strip; render before, stacked and
///   dragged out into `$STICKYNOTES_SHOTS`; quits when done
/// - `drop-resize`: on the same file as `stack-size`, pile a sheet of
///   another size onto a stack (by its body and by its header), drag it out
///   again and pile it onto the docked stack; check each drop resizes the
///   sheet's window at most once (the size is taken at once, only the move
///   glides) and the sizes follow the stack rules; print `MEASURE` with the
///   main thread's time per drop; quits when done
/// - `roundtrip`: check that saving keeps every stored font, ink and
///   strike-through, also after reopening and after on-screen edits
/// - `pictures`: background pictures (from `$STICKYNOTES_PICTURES_DIR`,
///   see `Scripts/make_test_pictures.swift`) on single notes, a stack, a
///   curl, the palette, a resize and a docked strip, rendered into
///   `$STICKYNOTES_SHOTS`; measures the contrast each note's inks get on
///   its sheet as drawn, and checks storing, replacing, removing, tearing
///   off and outside edits (`CHECK`, `MEASURE`); quits when done
/// - `preset-pictures`: give notes pictures (`$STICKYNOTES_PRESET`, e.g.
///   `B86C=/path/a.jpg;9CAF=/path/b.jpg`), save and quit
/// - `picture-strength`: on the first note with a picture, print the veil it
///   was loaded with (`VEIL`), check that an untouched note shows the
///   automatic veil, set 浓淡 by hand to several strengths and render each
///   (and the palette) into `$STICKYNOTES_SHOTS`, check what is stored and
///   that 自动 returns to the automatic veil; leaves 0.40 set, saves, quits
/// - `resize-grip`: on every open note, check the grip covers the
///   bottom-right square of the paper (`GRIP`), takes the clicks there and
///   leaves room for the toolbar chevrons; check a covered sheet shows none;
///   resize the first stack from its grip and check it stays one stack, keeps
///   its top-left corner and docks nowhere; render the notes into
///   `$STICKYNOTES_SHOTS` before and after; quit
/// - `edges`: draw sheets of every colour family, a sheet with a picture
///   and a docked strip offscreen and check their edge pixel by pixel (one
///   faint hairline, nothing brighter inside it); check which windows cast
///   the system shadow; render the notes as they lie over a light and a
///   dark backdrop into `$STICKYNOTES_SHOTS` (if set); quit
/// - `no-scrollbar`: fill a new note far past its height (run it with
///   `-AppleShowScrollBars Always` to stand in for a mouse or the "always"
///   setting) and check no note, plain, with a picture, stacked or docked,
///   shows a scroller; check the text still reaches its end by the wheel,
///   by the keys and by moving the insertion point, and that the text keeps
///   the same margin on both sides; render top and end into
///   `$STICKYNOTES_SHOTS`; quit
enum Scenario {
    static var name: String? { ProcessInfo.processInfo.environment["STICKYNOTES_SCENARIO"] }

    static func out(_ s: String) {
        FileHandle.standardOutput.write(Data((s + "\n").utf8))
    }

    static var notes: [NoteWindowController] {
        NSApp.windows.compactMap { $0.windowController as? NoteWindowController }
            .reduce(into: [NoteWindowController]()) { acc, c in if !acc.contains(where: { $0 === c }) { acc.append(c) } }
    }

    static func note(_ prefix: String) -> NoteWindowController? {
        notes.first { $0.id.hasPrefix(prefix) }
    }

    static func findButton(in view: NSView, action: String) -> NSButton? {
        if let b = view as? NSButton, b.action == NSSelectorFromString(action) { return b }
        for sub in view.subviews { if let b = findButton(in: sub, action: action) { return b } }
        return nil
    }

    // MARK: - Out of sight

    /// The lowest level there is: under the desktop picture and the window
    /// server's own backdrop, where nothing can be seen or clicked.
    static let hiddenLevel = Int(CGWindowLevelForKey(.minimumWindow))

    /// Runs before the app starts. Every window is kept at `hiddenLevel` and
    /// fully transparent on screen, whatever level and opacity the app gives
    /// it (offscreen renders use the opacity it asked for, `shownAlpha`). A
    /// watchdog ends the run at once if a window of this process is ever
    /// found higher up or not fully transparent.
    static func prepare() {
        guard name != nil else { return }
        keepWindowsOutOfSight()
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        let watchdog = Timer(timeInterval: 0.05, repeats: true) { _ in
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            for w in list where w[kCGWindowOwnerPID as String] as? Int == me {
                let layer = w[kCGWindowLayer as String] as? Int ?? Int.max
                let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
                guard layer > hiddenLevel || alpha > 0 else { continue }
                let number = w[kCGWindowNumber as String] as? Int ?? 0
                let window = NSApp.windows.first { $0.windowNumber == number }
                let content = window?.contentView.map { "\(type(of: $0))" } ?? "-"
                out("VISIBLE-WINDOW \(number) \(window.map { "\(type(of: $0))" } ?? "not an app window") showing \(content) layer \(layer) alpha \(alpha) \(w[kCGWindowBounds as String] ?? ""): stopping")
                exit(3)
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
    }

    private static var shownAlphaKey: UInt8 = 0

    /// The opacity the app gave a window (on screen it is kept at 0).
    static func shownAlpha(_ w: NSWindow) -> CGFloat {
        CGFloat((objc_getAssociatedObject(w, &shownAlphaKey) as? NSNumber)?.doubleValue ?? 1)
    }

    private static func keepWindowsOutOfSight() {
        let setLevel = #selector(setter: NSWindow.level)
        let setAlpha = #selector(setter: NSWindow.alphaValue)
        let order = #selector(NSWindow.order(_:relativeTo:))
        let regardless = #selector(NSWindow.orderFrontRegardless)   // does not go through order(_:relativeTo:)
        guard let levelMethod = class_getInstanceMethod(NSWindow.self, setLevel),
              let orderMethod = class_getInstanceMethod(NSWindow.self, order),
              let regardlessMethod = class_getInstanceMethod(NSWindow.self, regardless),
              let setAlphaMethod = class_getInstanceMethod(NSWindow.self, setAlpha) else {
            out("cannot keep windows out of sight: stopping")
            exit(3)
        }
        typealias SetLevel = @convention(c) (NSWindow, Selector, Int) -> Void
        typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
        typealias Regardless = @convention(c) (NSWindow, Selector) -> Void
        typealias SetAlpha = @convention(c) (NSWindow, Selector, CGFloat) -> Void
        let originalSetAlpha = unsafeBitCast(method_getImplementation(setAlphaMethod), to: SetAlpha.self)
        let originalSetLevel = unsafeBitCast(method_getImplementation(levelMethod), to: SetLevel.self)
        let originalOrder = unsafeBitCast(method_getImplementation(orderMethod), to: Order.self)
        let originalRegardless = unsafeBitCast(method_getImplementation(regardlessMethod), to: Regardless.self)
        let hidden = hiddenLevel
        let hide: (NSWindow) -> Void = { w in
            originalSetLevel(w, setLevel, hidden)
            originalSetAlpha(w, setAlpha, 0)
            // AppKit animates ordering and closing through helper windows of
            // its own, drawn at full opacity: no such animations.
            w.animationBehavior = .none
        }
        let newSetLevel: @convention(block) (NSWindow, Int) -> Void = { w, _ in hide(w) }
        let newSetAlpha: @convention(block) (NSWindow, CGFloat) -> Void = { w, alpha in
            objc_setAssociatedObject(w, &shownAlphaKey, NSNumber(value: Double(alpha)), .OBJC_ASSOCIATION_RETAIN)
            hide(w)
        }
        let newOrder: @convention(block) (NSWindow, Int, Int) -> Void = { w, place, other in
            hide(w)
            originalOrder(w, order, place, other)
        }
        let newRegardless: @convention(block) (NSWindow) -> Void = { w in
            hide(w)
            originalRegardless(w, regardless)
        }
        method_setImplementation(levelMethod, imp_implementationWithBlock(newSetLevel))
        method_setImplementation(setAlphaMethod, imp_implementationWithBlock(newSetAlpha))
        method_setImplementation(orderMethod, imp_implementationWithBlock(newOrder))
        method_setImplementation(regardlessMethod, imp_implementationWithBlock(newRegardless))
    }

    /// Runs each step `delay` seconds after the previous one finished (a
    /// window animation can hold the main thread, so the delays are counted
    /// from step to step, never from launch). Each step ends like a user
    /// event does, so AppKit closes the undo group it opened (one undo step
    /// per action, as for real clicks).
    static func run(_ steps: [(Double, () -> Void)]) {
        guard let (delay, step) = steps.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            step()
            if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                          timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(e, atStart: false)
            }
            run(Array(steps.dropFirst()))
        }
    }

    static func start() {
        if let name, name.hasPrefix("quit-after:"), let delay = Double(name.dropFirst("quit-after:".count)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { NSApp.terminate(nil) }
            return
        }
        if name == "selftest" { selfTest(); return }
        if name == "showcase" { showcase(); return }
        if name == "roundtrip" { roundTrip(); return }
        if name == "spread" { spread(); return }
        if name == "spread-shots" { spreadShots(); return }
        if name == "stack-size" { stackSize(); return }
        if name == "drop-resize" { dropResize(); return }
        if name == "shot" {
            run([(1.5, { render("shot", rect: sceneRegion, backdrop: .plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1))) }),
                 (0.2, { NSApp.terminate(nil) })])
            return
        }
        if name == "pictures" { pictures(); return }
        if name == "preset-pictures" { presetPictures(); return }
        if name == "edges" { edges(); return }
        if name == "paper-edge" { paperEdge(); return }
        if name == "picture-strength" { pictureStrength(); return }
        if name == "resize-grip" { resizeGrip(); return }
        if name == "control-contrast" { controlContrast(); return }
        if name == "no-scrollbar" { noScrollbar(); return }
    }

    // MARK: - No scroll bars

    /// Scrollers that could be seen in a window: present, shown and not
    /// faded out.
    static func visibleScrollers(in w: NSWindow) -> [NSScroller] {
        guard let root = w.contentView else { return [] }
        return allSubviews(of: root).compactMap { $0 as? NSScroller }
            .filter { !$0.isHiddenOrHasHiddenAncestor && $0.alphaValue > 0.01 && !$0.frame.isEmpty }
    }

    static func noScrollbar() {
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        var long: NoteWindowController!
        var scroll: NSScrollView { long.textView.enclosingScrollView! }
        /// How far the visible text is from the end it can scroll to.
        func gapToEnd() -> CGFloat {
            let clip = scroll.contentView
            let end = long.textView.frame.maxY + scroll.contentInsets.bottom
            return end - clip.bounds.maxY
        }
        func noScrollers(_ label: String) {
            for c in notes {
                let name = String(c.id.prefix(4))
                let sv = c.textView.enclosingScrollView!
                let windows = [c.window, c.flapWindow, c.shutterWindow].compactMap { $0 }
                let seen = windows.flatMap(visibleScrollers)
                check("\(label)-no-scroller-\(name)", !sv.hasVerticalScroller && !sv.hasHorizontalScroller && seen.isEmpty,
                      "vertical \(sv.hasVerticalScroller) horizontal \(sv.hasHorizontalScroller) seen \(seen.count)")
            }
        }
        func wheel(_ dy: Int32) {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0),
                  let e = NSEvent(cgEvent: cg) else { check("wheel-event", false, "no event"); return }
            scroll.scrollWheel(with: e)
        }
        run([
            (1.5, {
                out("SCROLLER-STYLE preferred \(NSScroller.preferredScrollerStyle == .legacy ? "legacy" : "overlay") show \(UserDefaults.standard.string(forKey: "AppleShowScrollBars") ?? "-")")
                let before = Set(notes.map(\.id))
                app.newNote(nil)
                long = notes.first { !before.contains($0.id) }
                guard long != nil else { check("new-note", false); NSApp.terminate(nil); return }
                let lines = (1...80).map { "第 \($0) 行：便签里的字很多，一直写到超出便签的高度为止。" }
                long.textView.insertText(lines.joined(separator: "\n"), replacementRange: NSRange(location: 0, length: 0))
                long.textView.setSelectedRange(NSRange(location: 0, length: 0))
                long.textView.scrollToBeginningOfDocument(nil)
            }),
            (0.6, {
                long.textView.layoutManager?.ensureLayout(for: long.textView.textContainer!)
                let clip = scroll.contentView
                check("overflows", long.textView.frame.height > clip.bounds.height * 2,
                      "text \(long.textView.frame.height) visible \(clip.bounds.height)")
                check("starts-at-top", clip.bounds.minY <= 1, "\(clip.bounds.minY)")
                // Nothing reserved for a scroller: the text spans the sheet
                // and keeps the same margin left and right.
                let inset = long.textView.textContainerInset.width
                check("full-width", abs(clip.frame.width - scroll.frame.width) < 0.5
                      && abs(long.textView.frame.width - scroll.frame.width) < 0.5
                      && abs(scroll.frame.width - long.sheetView.bounds.width) < 0.5,
                      "clip \(clip.frame.width) text \(long.textView.frame.width) scroll \(scroll.frame.width) sheet \(long.sheetView.bounds.width)")
                let used = long.textView.textContainer!.size.width
                check("even-margins", abs((long.textView.frame.width - used) / 2 - inset) < 0.5,
                      "container \(used) in \(long.textView.frame.width), inset \(inset)")
                noScrollers("top")
                render("no-scrollbar-top", rect: long.window!.frame.insetBy(dx: -30, dy: -30), backdrop: .plain(light))
                for _ in 0..<200 { wheel(-400) }
            }),
            (0.6, {
                check("wheel-reaches-end", abs(gapToEnd()) < 2, "gap \(gapToEnd())")
                noScrollers("wheel")
                render("no-scrollbar-end", rect: long.window!.frame.insetBy(dx: -30, dy: -30), backdrop: .plain(light))
                for _ in 0..<200 { wheel(400) }
            }),
            (0.6, {
                check("wheel-back-to-top", scroll.contentView.bounds.minY <= 1, "\(scroll.contentView.bounds.minY)")
                long.window?.makeFirstResponder(long.textView)
                long.textView.moveToEndOfDocument(nil)
            }),
            (0.6, {
                let glyphs = long.textView.layoutManager!.glyphRange(forBoundingRect: long.textView.visibleRect,
                                                                    in: long.textView.textContainer!)
                let end = long.textView.layoutManager!.numberOfGlyphs
                check("caret-follows-to-end", NSMaxRange(glyphs) >= end && gapToEnd() < 20,
                      "visible to \(NSMaxRange(glyphs)) of \(end), gap \(gapToEnd())")
                long.textView.moveToBeginningOfDocument(nil)
            }),
            (0.6, {
                check("caret-follows-to-top", scroll.contentView.bounds.minY <= 1, "\(scroll.contentView.bounds.minY)")
                for _ in 0..<40 { long.textView.pageDown(nil) }
            }),
            (0.6, {
                check("page-down-reaches-end", gapToEnd() < 20, "gap \(gapToEnd())")
                noScrollers("keys")
                // Stacked: the long note piled onto another sheet (the
                // file's docked and picture notes are checked every round).
                let other = notes.first { $0 !== long && !$0.isDocked && $0.window?.isVisible == true }
                if let other, let target = other.window?.frame.origin {
                    long.window!.setFrameOrigin(NSPoint(x: target.x + 20, y: target.y - 15))
                    app.finishDrag(of: long, wholeStack: false)
                }
            }),
            (1.0, {
                noScrollers("stacked")
                NSApp.terminate(nil)
            }),
        ])
    }

    // MARK: - Resize grip

    static func resizeGrip() {
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        var stack: [NoteWindowController] = []
        var before: [NSRect] = []
        run([
            (1.5, {
                render("grip-before", rect: sceneRegion, backdrop: .plain(light))
                let side = StackLayout.resizeGripSide
                for c in notes where c.window?.isVisible == true && !c.isDocked {
                    let paper = c.sheetView.paperRect
                    let expected = NSRect(x: paper.maxX - side, y: paper.minY, width: side, height: side)
                    let grip = c.resizeGrip.convert(c.resizeGrip.bounds, to: nil)
                    let name = String(c.id.prefix(4))
                    out("GRIP \(name) \(Int(grip.minX)) \(Int(grip.minY)) \(Int(grip.width)) \(Int(grip.height)) covered \(c.isCovered)")
                    if c.isCovered && !c.isPeekedAt {
                        check("grip-hidden-under-\(name)", c.resizeGrip.isHidden)
                        continue
                    }
                    check("grip-place-\(name)", grip == expected && !c.resizeGrip.isHidden, "\(grip) vs \(expected)")
                    // Every point of the square reaches the grip, up to its edges.
                    let probes = [0.5, side / 2, side - 0.5].flatMap { x in [0.5, side / 2, side - 0.5].map { y in
                        NSPoint(x: expected.minX + x, y: expected.minY + y) } }
                    let hits = probes.allSatisfy { c.window?.contentView?.hitTest($0) === c.resizeGrip }
                    check("grip-takes-clicks-\(name)", hits)
                    let chevrons = [c.expandButton, c.formatBar.arrangedSubviews.last].compactMap { $0 }
                        .filter { !$0.isHidden && $0.superview?.isHidden != true }
                        .map { $0.convert($0.bounds, to: nil) }
                    check("grip-clear-of-chevrons-\(name)", chevrons.allSatisfy { !$0.intersects(expected) })
                }
                // The first stack of two or more, resized from its grip.
                guard let top = notes.first(where: { app.stackMembers(of: $0).count > 1 && !$0.isCovered && !$0.isDocked }) else {
                    out("no stack"); return
                }
                stack = app.stackMembers(of: top)
                before = stack.map { $0.window!.frame }
                let frames = top.beginResize()
                for (w, f) in zip(frames.map(\.0), StackLayout.resized(frames.map(\.1), dx: 60, dy: -50, minimum: top.window!.minSize)) {
                    w.setFrame(f, display: true)
                }
                top.endResize()
            }),
            (1.0, {
                let after = stack.map { $0.window!.frame }
                let together = app.stackMembers(of: stack[0]).count == stack.count
                let corner = zip(before, after).allSatisfy { $0.minX == $1.minX && $0.maxY == $1.maxY
                    && $1.width == $0.width + 60 && $1.height == $0.height + 50 }
                check("grip-stack-stays-one", together && corner && !stack.contains { $0.isDocked }, "\(before) → \(after)")
                render("grip-after", rect: sceneRegion, backdrop: .plain(light))
                app.saveNow()
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ])
    }

    // MARK: - Control contrast

    /// The controls measured: the toolbar's icons (the ink dot shows a
    /// colour, not an icon), close, plus, the stack count and the grip.
    static func measuredControls(of c: NoteWindowController) -> [(String, NSView)] {
        let names = ["bold", "italic", "underline", "checklist", "smaller", "larger", "palette", "collapse"]
        let icons = c.formatBar.arrangedSubviews.filter { $0 is HoverButton }
        var list: [(String, NSView)] = icons.enumerated().map { i, v in ("bar-\(i < names.count ? names[i] : "\(i)")", v) }
        list += [("close", c.closeButton), ("plus", c.plusButton), ("badge", c.stackBadge), ("grip", c.resizeGrip)]
        return list
    }

    /// The note's window drawn offscreen at 2x, the frosted material left
    /// out (it is stood in for by `material` when measuring).
    static func drawnNote(_ root: NSView) -> NSBitmapImageRep? {
        let effects = allSubviews(of: root).compactMap { $0 as? NSVisualEffectView }.filter { !$0.isHidden }
        effects.forEach { $0.isHidden = true }
        defer { effects.forEach { $0.isHidden = false } }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(root.bounds.width * 2),
                                         pixelsHigh: Int(root.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = root.bounds.size
        root.cacheDisplay(in: root.bounds, to: rep)
        return rep
    }

    static func drawnLuminance(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int, over m: RGBA) -> Double {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
        let a = Double(c.alphaComponent)
        return RGBA(r: Double(c.redComponent) * a + m.r * (1 - a), g: Double(c.greenComponent) * a + m.g * (1 - a),
                    b: Double(c.blueComponent) * a + m.b * (1 - a), a: 1).luminance
    }

    /// The pixels of each control's glyph (offsets in its 2x rectangle),
    /// found once on a calm sheet: where drawing the control changes the
    /// sheet most.
    static var glyphPixels: [String: [Int]] = [:]

    struct ControlReading {
        var median: Double   // over the glyph's pixels: what the eye reads
        var worst: Double    // 5th percentile (mostly the glyph's soft edge)
        var under: Double    // median luminance of the sheet under the glyph
    }

    /// Each control's glyph against the sheet right under it, as drawn: the
    /// note is drawn with and without its controls and every glyph pixel
    /// compared (WCAG contrast of the drawn pixel with the one under it).
    static func readControls(_ c: NoteWindowController, over material: RGBA) -> [String: ControlReading] {
        guard let root = c.window?.contentView else { return [:] }
        // Windows kept out of sight get no display pass of their own.
        for v in [root] + allSubviews(of: root) { v.needsLayout = true }
        c.window?.layoutIfNeeded()
        let list = measuredControls(of: c)
        let shown = list.filter { !$0.1.isHidden && $0.1.alphaValue > 0.01 && $0.1.superview?.isHidden != true }
            .map { ($0.0, $0.1, $0.1.convert($0.1.bounds, to: nil)) }
        guard let with = drawnNote(root) else { return [:] }
        // Hidden as a whole: hiding a stack view's own items re-lays it out.
        let covers: [NSView] = [c.formatBar, c.closeButton, c.plusButton, c.stackBadge, c.resizeGrip]
        let wasHidden = covers.map(\.isHidden)
        covers.forEach { $0.isHidden = true }
        let without = drawnNote(root)
        for (v, h) in zip(covers, wasHidden) { v.isHidden = h }
        guard let without else { return [:] }
        var readings: [String: ControlReading] = [:]
        for (name, _, r) in shown {
            let x0 = Int((r.minX * 2).rounded()), x1 = Int((r.maxX * 2).rounded())
            let y0 = Int((r.minY * 2).rounded()), y1 = Int((r.maxY * 2).rounded())
            let w = x1 - x0
            var pairs: [(Double, Double)] = []
            for py in y0..<y1 { for px in x0..<x1 {
                let row = with.pixelsHigh - 1 - py
                guard px >= 0, px < with.pixelsWide, row >= 0, row < with.pixelsHigh else { pairs.append((0, 0)); continue }
                pairs.append((drawnLuminance(with, px, row, over: material), drawnLuminance(without, px, row, over: material)))
            } }
            if glyphPixels[name] == nil {
                let d = pairs.map { abs($0.0 - $0.1) }
                let top = d.max() ?? 0
                glyphPixels[name] = top < 0.002 ? [] : d.indices.filter { d[$0] >= top * 0.8 }
                out("GLYPH \(name) \(glyphPixels[name]!.count) pixels in \(w)x\(y1 - y0)")
            }
            let mask = glyphPixels[name]!.filter { $0 < pairs.count }
            guard !mask.isEmpty else { continue }
            let ratios = mask.map { i in (max(pairs[i].0, pairs[i].1) + 0.05) / (min(pairs[i].0, pairs[i].1) + 0.05) }.sorted()
            let under = mask.map { pairs[$0].1 }.sorted()
            readings[name] = ControlReading(median: ratios[ratios.count / 2], worst: ratios[ratios.count * 5 / 100],
                                            under: under[under.count / 2])
        }
        return readings
    }

    static func describe(_ label: String, _ r: [String: ControlReading]) -> String {
        let bar = r.filter { $0.key.hasPrefix("bar-") }.map(\.value)
        var s = label
        if !bar.isEmpty {
            s += String(format: " toolbar %.2f (weakest icon; edges %.2f) under-L %.3f", bar.map(\.median).min()!,
                        bar.map(\.worst).min()!, bar.map(\.under).min()!)
        }
        for name in ["close", "plus", "badge", "grip"] {
            if let v = r[name] { s += String(format: " | %@ %.2f", name, v.median) }
        }
        return s
    }

    static func controlContrast() {
        let env = ProcessInfo.processInfo.environment
        let dir = env["STICKYNOTES_PICTURES_DIR"] ?? ""
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        let dark = NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)
        // The stand-ins `render` uses for the frosted material.
        let materials: [(String, RGBA)] = [("light", RGBA(light.blended(withFraction: 0.12, of: .white)!)),
                                           ("dark", RGBA(dark.blended(withFraction: 0.12, of: .white)!))]
        var c: NoteWindowController!
        func around(_ c: NoteWindowController) -> NSRect { c.window!.frame.insetBy(dx: -24, dy: -24).integral }
        run([(1.5, {
            guard let top = notes.first(where: { app.stackMembers(of: $0).count > 1 && !$0.isCovered && !$0.isDocked }) else {
                out("no stack"); out("DONE"); NSApp.terminate(nil); return
            }
            c = top
            c.expandBarAction()
            c.setChromeVisible(true)
        }), (0.8, {
            // Glass: every colour family, over a light and a dark desk.
            var glass: [String: Double] = [:]
            let stored = c.backgroundColor
            for (mName, m) in materials {
                for family in ColorFamily.allCases {
                    c.setBackground(family.storedColor.nsColor)
                    let r = readControls(c, over: m)
                    out("CONTRAST " + describe("glass-\(family.rawValue)-\(mName)", r))
                    for (k, v) in r { glass[k] = min(glass[k] ?? .infinity, v.median) }
                }
            }
            c.setBackground(stored)
            out("GLASS-WEAKEST " + glass.keys.sorted().map { String(format: "%@ %.2f", $0, glass[$0]!) }.joined(separator: " | "))
            render("cc-glass", rect: around(c), backdrop: .plain(light))
            // Pictures, at the automatic veil and from 最淡 to 最浓.
            let veils: [Double?] = [nil, 0.95, 0.8, 0.6, 0.45, 0.3, 0.15, 0.0]
            for picture in ["bright", "mid", "dark", "busy"] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(picture).jpg")
                guard FileManager.default.fileExists(atPath: url.path) else { out("no picture \(picture)"); continue }
                do { try c.setPicture(from: url) } catch { check("set-\(picture)", false, "\(error)"); continue }
                for veil in veils {
                    c.setPictureVeil(veil)
                    let label = "\(picture)-" + (veil.map { String(format: "%.2f", $0) } ?? "auto")
                    let r = readControls(c, over: RGBA(r: 1, g: 1, b: 1, a: 1))
                    out("CONTRAST " + describe(label + String(format: " (veil %.2f)", c.glassTint.veil), r))
                    // Toolbar icons: WCAG non-text contrast. The quieter
                    // controls (drawn faded on purpose): at least what they
                    // get on glass.
                    let bar = r.filter { $0.key.hasPrefix("bar-") }.map(\.value.median).min() ?? 0
                    check("toolbar-readable-\(label)", bar >= 3.0, String(format: "%.2f", bar))
                    for name in ["close", "plus", "badge", "grip"] {
                        guard let v = r[name], let g = glass[name] else { continue }
                        check("\(name)-as-on-glass-\(label)", v.median >= g - 0.02, String(format: "%.2f vs glass %.2f", v.median, g))
                    }
                    if veil == nil || veil == 0.95 || veil == 0.3 || veil == 0.0 {
                        render("cc-\(label)", rect: around(c), backdrop: .plain(light))
                    }
                }
            }
            out("DONE")
        }), (0.3, { NSApp.terminate(nil) })])
    }

    // MARK: - Picture strength

    static func pictureStrength() {
        var c: NoteWindowController!
        var automatic: CGFloat = 0
        func around(_ c: NoteWindowController) -> NSRect { c.window!.frame.insetBy(dx: -24, dy: -24).integral }
        func shoot(_ name: String) {
            render(name, rect: around(c), backdrop: .plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)))
        }
        var steps: [(Double, () -> Void)] = [(1.5, {
            guard let found = notes.first(where: { $0.pictureName != nil }) else { out("no note with a picture"); out("DONE"); NSApp.terminate(nil); return }
            c = found
            automatic = app.picture(named: c.pictureName!)?.veil ?? -1
            out(String(format: "VEIL %@ chosen %@ shown %.2f automatic %.2f", String(c.id.prefix(4)),
                       c.pictureVeil.map { String(format: "%.2f", $0) } ?? "auto", c.glassTint.veil, automatic))
            if c.pictureVeil == nil {
                check("veil-untouched-is-automatic", abs(c.glassTint.veil - automatic) < 0.0001)
                shoot("strength-auto")
            }
        })]
        for veil in [0.9, 0.6, 0.3, 0.0] {
            steps.append((0.3, {
                c.setPictureVeil(veil)
                check(String(format: "veil-set-%.2f", veil), abs(Double(c.glassTint.veil) - veil) < 0.0001
                      && c.noteData.backgroundImageVeil == veil)
                shoot(String(format: "strength-%.2f", veil))
            }))
        }
        steps += [
            (0.3, {
                c.setPictureVeil(nil)
                check("veil-auto-again", c.pictureVeil == nil && c.noteData.backgroundImageVeil == nil
                      && abs(c.glassTint.veil - automatic) < 0.0001)
                c.setPictureVeil(0.4)
                c.setChromeVisible(true)
                c.expandBarAction()
            }),
            (0.8, {
                let f = c.window!.frame
                let rect = NSRect(x: f.minX - 150, y: f.minY - 30, width: f.width + 300, height: f.height + 480).integral
                render("strength-palette", rect: rect, backdrop: .plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)),
                       overlay: { drawPalette(of: c, in: $0) })
                app.saveNow()
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ]
        run(steps)
    }

    // MARK: - Docked strips

    /// Draws docked strips offscreen into PNGs (no window): every edge,
    /// one sheet and a stack, a long title, every colour family, over a
    /// light and a dark backdrop. Writes into STICKYNOTES_SHOTS (or the
    /// current directory).
    static func paperEdge() {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STICKYNOTES_SHOTS"]
                      ?? FileManager.default.currentDirectoryPath)
        let backdrops: [(String, NSColor)] = [("light", NSColor(srgbRed: 0.965, green: 0.965, blue: 0.97, alpha: 1)),
                                              ("dark", NSColor(srgbRed: 0.17, green: 0.17, blue: 0.19, alpha: 1))]
        let cases: [(String, String, Int)] = [("one", "规划需求", 1), ("stack", "规划需求", 4), ("two", "Plan Q3", 2),
                                              ("long", "这是一个非常非常长的便签标题，需要截断才能放下", 3)]
        for family in ColorFamily.allCases {
            for (backdrop, colour) in backdrops {
                for edge in DockEdge.allCases {
                    for (label, title, count) in cases {
                        var length = ShutterView.preferredLength(title: title, count: count, edge: edge)
                        length = min(length, 220)   // a note 220 pt long: the strip never outgrows it
                        let size = edge.runsHorizontally ? NSSize(width: length, height: Look.stripThickness)
                                                         : NSSize(width: Look.stripThickness, height: length)
                        let view = ShutterView(frame: NSRect(origin: .zero, size: size))
                        view.edge = edge
                        view.family = family
                        view.title = title
                        view.sheetCount = count
                        let margin: CGFloat = 6
                        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
                        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * 2),
                                                         pixelsHigh: Int(canvas.height * 2), bitsPerSample: 8,
                                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                        rep.size = canvas
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                        colour.setFill()
                        NSRect(origin: .zero, size: canvas).fill()
                        let t = NSAffineTransform()
                        t.translateX(by: margin, yBy: margin)
                        t.concat()
                        view.draw(view.bounds)
                        NSGraphicsContext.restoreGraphicsState()
                        let name = "strip-\(family.rawValue)-\(backdrop)-\(edge.rawValue)-\(label).png"
                        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
                        out("SHOT \(name) \(Int(size.width))x\(Int(size.height))")
                    }
                }
            }
        }
        out("DONE")
        NSApp.terminate(nil)
    }

    // MARK: - Edges

    static func edges() {
        run([(1.5, {
            checkEdges()
            render("edges-light", rect: sceneRegion, backdrop: .plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)))
            render("edges-dark", rect: sceneRegion, backdrop: .plain(NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)))
            out("DONE")
        }), (0.2, { NSApp.terminate(nil) })])
    }

    /// One row of a view drawn at 2x, laid over an opaque grey: luminance
    /// of each pixel from the left edge (`fromLeft`) or the bottom.
    static func edgeProfile(of view: NSView, at offset: CGFloat, fromLeft: Bool, over grey: Double = 0.5,
                            pixels n: Int = 12) -> [Double] {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (0..<n).compactMap { i in
            let x = fromLeft ? i : Int(offset * 2)
            let y = fromLeft ? rep.pixelsHigh - 1 - Int(offset * 2) : rep.pixelsHigh - 1 - i
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
            let a = Double(c.alphaComponent)
            let over = RGBA(r: Double(c.redComponent) * a + grey * (1 - a), g: Double(c.greenComponent) * a + grey * (1 - a),
                            b: Double(c.blueComponent) * a + grey * (1 - a), a: 1)
            return over.luminance
        }
    }

    /// Outermost pixel: the hairline (darker than the sheet). Every pixel
    /// further in, up to 6 pt: the sheet itself, no brighter inner line.
    static func edgeIsOneHairline(_ p: [Double]) -> (Bool, String) {
        guard p.count == 12 else { return (false, "no pixels") }
        let inside = p[11]
        let flat = p[1...].allSatisfy { abs($0 - inside) < 0.004 }
        return (p[0] < inside - 0.02 && flat, p.map { String(format: "%.3f", $0) }.joined(separator: " "))
    }

    static func checkEdges() {
        let frame = NSRect(x: 0, y: 0, width: 220, height: 180)
        let solid = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { r in
            NSColor(srgbRed: 0.15, green: 0.25, blue: 0.45, alpha: 1).setFill(); r.fill(); return true
        }
        var sheets: [(String, GlassTintView)] = ColorFamily.allCases.map { family in
            let v = GlassTintView(frame: frame)
            v.accent = Palette.accent(for: family.storedColor.nsColor)
            return (family.rawValue, v)
        }
        let pictured = GlassTintView(frame: frame)
        pictured.picture = solid
        pictured.veil = 0.45
        sheets.append(("picture", pictured))
        for (label, v) in sheets {
            for (side, fromLeft) in [("left", true), ("bottom", false)] {
                let (ok, detail) = edgeIsOneHairline(edgeProfile(of: v, at: 90, fromLeft: fromLeft))
                check("edge-\(label)-\(side)", ok, detail)
            }
        }
        // Docked strip (top edge): one sheet leaves the room for the sheets
        // underneath empty, then its own side is one hairline; a stack
        // fills that room with the sheets underneath.
        let strip = ShutterView(frame: NSRect(x: 0, y: 0, width: 200, height: Look.stripThickness))
        strip.edge = .top
        strip.title = "测"
        let room = Int(PaperEdge.step * CGFloat(PaperEdge.maxUnder) * 2)   // pixels at 2x
        let p = edgeProfile(of: strip, at: 24, fromLeft: false, over: 0.5, pixels: room + 12)
        let grey = RGBA(r: 0.5, g: 0.5, b: 0.5, a: 1).luminance
        let empty = p.prefix(room).allSatisfy { abs($0 - grey) < 0.004 }
        let sheet = Array(p.dropFirst(room))
        let (ok, _) = edgeIsOneHairline(sheet)
        check("edge-strip", empty && ok, p.map { String(format: "%.3f", $0) }.joined(separator: " "))
        strip.sheetCount = 4
        let stacked = edgeProfile(of: strip, at: 24, fromLeft: false, over: 0.5, pixels: room + 12)
        check("edge-strip-stack", stacked.first.map { abs($0 - grey) > 0.02 } == true,
              stacked.map { String(format: "%.3f", $0) }.joined(separator: " "))
        // The window server casts the shadow of notes and strips; the flap
        // overlay casts none of its own.
        for c in notes {
            check("shadow-\(c.id.prefix(4))", c.window?.hasShadow == true && c.flapWindow?.hasShadow == false
                  && (c.shutterWindow?.hasShadow ?? true))
        }
    }

    // MARK: - Pictures

    static func presetPictures() {
        let preset = ProcessInfo.processInfo.environment["STICKYNOTES_PRESET"] ?? ""
        run([(1.0, {
            for pair in preset.split(separator: ";") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, let c = note(parts[0]) else { out("PRESET \(pair) no such note"); continue }
                do {
                    try c.setPicture(from: URL(fileURLWithPath: parts[1]))
                    out("PRESET \(parts[0]) \(c.pictureName ?? "-") veil \(c.glassTint.veil)")
                } catch {
                    out("PRESET \(parts[0]) failed: \(error)")
                }
            }
            app.saveNow()
            out("DONE")
            NSApp.terminate(nil)
        })])
    }

    /// The sheet as drawn (picture, veil and colour wash, without the text)
    /// against the inks the note shows on it: the lowest contrast anywhere.
    static func measure(_ c: NoteWindowController, _ label: String) {
        guard let tint = c.glassTint, let drawn = image(of: tint, scale: 2),
              let cg = drawn.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let layout = c.textView.layoutManager as? ChecklistLayoutManager else {
            check("readable-\(label)", false, "no sheet"); return
        }
        let inset = Int(Look.radius * 2) + 2   // the rounded corners are not paper
        let paper = cg.cropping(to: CGRect(x: inset, y: inset, width: cg.width - inset * 2, height: cg.height - inset * 2)) ?? cg
        let pixels = PictureReadability.pixels(of: paper, side: 192)
        let family = Palette.family(of: c.backgroundColor)
        let count = RGBA(r: family.titleInk.r, g: family.titleInk.g, b: family.titleInk.b, a: PictureReadability.countOpacity)
        let body = RGBA(Look.ink), box = RGBA(layout.stroke)
        var title = Double.infinity, open = Double.infinity, text = Double.infinity, ring = Double.infinity
        for p in pixels {
            title = min(title, family.titleInk.contrast(with: p))
            open = min(open, count.over(p).contrast(with: p))
            text = min(text, body.contrast(with: p))
            ring = min(ring, box.contrast(with: p))
        }
        let darkest = pixels.map(\.luminance).min() ?? 0
        out(String(format: "MEASURE %@ family %@ veil %.2f darkest-luminance %.3f title %.2f count %.2f body %.2f checkbox %.2f",
                   label, family.rawValue, tint.veil, darkest, title, open, text, ring))
        check("readable-\(label)", title >= PictureReadability.titleMinimum && open >= PictureReadability.titleMinimum
              && text >= PictureReadability.bodyMinimum && ring >= PictureReadability.boxMinimum)
    }

    static func storedPictures() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: app.pictures.directory.path)) ?? [])
            .filter(PictureStore.isPictureName).sorted()
    }

    static func savedNotes() -> [NoteData] {
        (try? Data(contentsOf: AppEnvironment.current.notesFileURL))
            .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) } ?? []
    }

    /// A one-colour picture of its own (a file no other note uses).
    static func writeSwatchPicture(_ color: CGColor) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stickynotes-swatch-\(UUID().uuidString).png")
        guard let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? url : nil
    }

    /// Fixture: B86C, 9CAF, 02AF, A4CE side by side, and a stack of three
    /// (41A9 under 07D2 under 4EF9), none docked, none with a picture yet.
    static func pictures() {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["STICKYNOTES_PICTURES_DIR"] else { out("no STICKYNOTES_PICTURES_DIR"); out("DONE"); return }
        func file(_ name: String) -> URL { URL(fileURLWithPath: dir).appendingPathComponent("\(name).jpg") }
        let plain = Backdrop.plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1))
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        func around(_ c: NoteWindowController, _ pad: CGFloat = 30) -> NSRect {
            (c.window?.frame ?? .zero).insetBy(dx: -pad, dy: -pad).intersection(sceneRegion)
        }
        let bright = { note("B86C")! }, dark = { note("9CAF")! }, busy = { note("02AF")! }
        let none = { note("A4CE")! }, top = { note("4EF9")! }
        var noneBefore: NoteData?
        var busyFile = "", tornFile = ""
        let steps: [(Double, () -> Void)] = [
            (1.5, {
                // The same notes before they get a picture.
                render("before-overview", rect: sceneRegion, backdrop: plain)
                render("before-bright", rect: around(bright()), backdrop: plain)
                render("before-dark", rect: around(dark()), backdrop: plain)
                render("before-busy", rect: around(busy()), backdrop: plain)
            }),
            (0.3, {
                noneBefore = none().noteData
                for (c, picture) in [(bright(), "bright"), (dark(), "dark"), (busy(), "busy"),
                                     (note("41A9")!, "dark"), (top(), "text")] {
                    do { try c.setPicture(from: file(picture)) } catch { check("set-\(picture)", false, "\(error)") }
                }
                let named = [bright(), dark(), busy(), top()]
                check("picture-set", named.allSatisfy { $0.showsPicture && $0.pictureName.map(PictureStore.isPictureName) == true })
                check("picture-shared-file", note("41A9")?.pictureName == dark().pictureName && storedPictures().count == 4,
                      "\(storedPictures())")
                check("glass-off-under-picture", named.allSatisfy { $0.glassMaterial.isHidden } && !none().glassMaterial.isHidden)
                check("picture-box-stroke", (bright().textView.layoutManager as? ChecklistLayoutManager)?.stroke == Look.pictureBoxStroke
                      && (none().textView.layoutManager as? ChecklistLayoutManager)?.stroke == Look.boxStroke)
                let saved = savedNotes()
                check("picture-saved", saved.first { $0.id.hasPrefix("B86C") }?.backgroundImage == bright().pictureName
                      && saved.first { $0.id.hasPrefix("A4CE") }?.backgroundImage == nil)
                busyFile = busy().pictureName ?? ""
            }),
            (0.6, {
                render("overview", rect: sceneRegion, backdrop: plain)
                render("overview-document", rect: sceneRegion, backdrop: .busy(.document))
                for (c, label) in [(bright(), "bright"), (dark(), "dark"), (busy(), "busy"), (top(), "text")] { measure(c, label) }
            }),
            (0.3, {
                for c in [bright(), dark(), busy(), none()] { c.expandBarAction() }
                bright().setChromeVisible(true)
            }),
            (0.6, {
                render("note-bright", rect: around(bright()), backdrop: plain)
                render("note-dark", rect: around(dark()), backdrop: plain)
                render("note-busy", rect: around(busy()), backdrop: plain)
                render("note-none", rect: around(none()), backdrop: plain)
                render("note-none-document", rect: around(none()), backdrop: .busy(.document))
                render("stack", rect: around(top(), 40), backdrop: plain)
                bright().setChromeVisible(false)
                for c in [bright(), dark(), busy(), none()] { c.collapseBarAction() }
            }),
            // Peek under the stack's top sheet; then curl a picture note.
            (0.3, {
                guard let w = top().window else { return }
                top().curlFollow(pointInWindow: NSPoint(x: w.frame.width * 0.42, y: w.frame.height * 0.30))
            }),
            (0.6, { render("stack-peek", rect: around(top(), 40), backdrop: plain) }),
            (0.3, {
                top().curlRelease()
                guard let w = bright().window else { return }
                bright().curlFollow(pointInWindow: NSPoint(x: w.frame.width * 0.45, y: w.frame.height * 0.32))
            }),
            (0.6, { render("curl", rect: around(bright(), 40), backdrop: .busy(.document)) }),
            (0.4, {
                bright().curlRelease()
                for c in [bright(), none()] { c.expandBarAction() }
            }),
            (0.8, {
                for (c, name) in [(none(), "palette-none"), (bright(), "palette-picture")] {
                    let f = c.window!.frame
                    let rect = NSRect(x: max(0, f.midX - 290), y: f.minY - 30, width: 580, height: f.height + 120)
                        .intersection(sceneRegion)
                    render(name, rect: rect, backdrop: plain, overlay: { drawPalette(of: c, in: $0) })
                }
                for c in [bright(), none()] { c.collapseBarAction() }
                // Resized: the picture still fills the sheet, cropped.
                bright().window?.setFrame(NSRect(x: 24, y: 520, width: 420, height: 230), display: true)
                busy().window?.setFrame(NSRect(x: 596, y: 250, width: 190, height: 560), display: true)
            }),
            (0.6, {
                check("resized-picture-fills", bright().glassTint.frame == bright().sheetView.paperRect)
                render("resized", rect: NSRect(x: 0, y: 200, width: 900, height: 640).intersection(sceneRegion), backdrop: plain)
                bright().window?.setFrame(NSRect(x: 24, y: 330, width: 270, height: 420), display: true)
                busy().window?.setFrame(NSRect(x: 596, y: 330, width: 270, height: 420), display: true)
                // Dock the dark note at the top edge.
                let d = dark()
                d.window?.setFrameOrigin(NSPoint(x: 330, y: visible.maxY - d.window!.frame.height - 3))
                app.finishDrag(of: d, wholeStack: true)
            }),
            // The collapse waits while the pointer is over the note; the
            // real pointer may happen to be there: roll it up directly.
            (1.6, { if !dark().isStripVisible { out("NOTE pointer over the docked note: rolling it up directly"); dark().collapseToTab() } }),
            (1.2, {
                let d = dark()
                check("picture-docks", d.isDocked && d.isStripVisible && d.window?.isVisible == false)
                render("docked", rect: NSRect(x: 0, y: visible.maxY - 260, width: 1470, height: 260), backdrop: plain)
                d.expandFromDock(collapseAfter: 8)
            }),
            (1.0, {
                render("docked-rolled-out", rect: NSRect(x: 0, y: 300, width: 1470, height: 623).intersection(sceneRegion), backdrop: plain)
                let d = dark()
                d.window?.setFrameOrigin(NSPoint(x: 310, y: 330))
                app.finishDrag(of: d, wholeStack: true)
            }),
            (0.6, {
                check("picture-undocks", !dark().isDocked && dark().showsPicture)
                // Another tool rewrites a note's text the documented way, and
                // drops the picture field of another note altogether.
                editOutside { notes in
                    for i in notes.indices {
                        let id = notes[i]["id"] as! String
                        if id.hasPrefix("B86C") { notes[i]["rtfBase64"] = ""; notes[i]["text"] = "外部改写\n☐ 新事项\n☑ 已办" }
                        if id.hasPrefix("02AF") { notes[i].removeValue(forKey: "backgroundImage") }
                    }
                }
            }),
            (1.8, {
                check("outside-text-keeps-picture", bright().plainText == "外部改写\n☐ 新事项\n☑ 已办" && bright().showsPicture)
                check("outside-missing-field-keeps-picture", busy().showsPicture && busy().pictureName == busyFile)
                app.saveNow()
                check("outside-picture-written-back", savedNotes().first { $0.id.hasPrefix("02AF") }?.backgroundImage == busyFile)
                // Replacing a picture deletes the one no note uses any more.
                do { try busy().setPicture(from: file("bright")) } catch { check("replace", false, "\(error)") }
                check("replaced-picture-deleted", busy().pictureName == bright().pictureName && !storedPictures().contains(busyFile),
                      "\(storedPictures())")
                // A picture of its own on the plain note, then taken off again.
                if let swatch = writeSwatchPicture(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.3, alpha: 1)) {
                    try? none().setPicture(from: swatch)
                    let own = none().pictureName ?? "-"
                    try? FileManager.default.removeItem(at: swatch)
                    check("original-gone-picture-stays", storedPictures().contains(own) && none().showsPicture)
                    none().removePicture()
                    check("removed-picture-deleted", !storedPictures().contains(own) && !none().showsPicture
                          && !none().glassMaterial.isHidden)
                    let back = none().noteData
                    check("removed-picture-data-as-before", noteBefore(noneBefore, equals: back))
                    let saved = savedNotes().first { $0.id == back.id }
                    check("removed-picture-saved-as-before", saved.map { noteBefore(noneBefore, equals: $0) } ?? false)
                }
                // Torn off: its picture (no other note uses it) stays for
                // ⇧⌘T, and comes back with it.
                tornFile = top().pictureName ?? "-"
                top().tearOff()
            }),
            (1.0, {
                check("torn-picture-kept", note("4EF9") == nil && storedPictures().contains(tornFile))
                app.restoreTornNote(nil)
            }),
            (1.0, {
                check("restored-with-picture", note("4EF9")?.showsPicture == true && note("4EF9")?.pictureName == tornFile)
                out("PICTURES \(storedPictures().joined(separator: " "))")
                out("DONE")
                NSApp.terminate(nil)
            }),
        ]
        run(steps)
    }

    /// Same note as before, ignoring where it sits now.
    static func noteBefore(_ before: NoteData?, equals after: NoteData) -> Bool {
        guard var before else { return false }
        before.frame = after.frame
        return (try? NoteStore.encode([before])) == (try? NoteStore.encode([after]))
    }

    // MARK: - Showcase

    /// The area the renders cover: the visible part of the 1470×956 pt screen
    /// the fixtures are laid out for.
    static let sceneRegion = NSRect(x: 0, y: 87, width: 1470, height: 836)

    enum Backdrop {
        case plain(NSColor)
        case busy(BusyBackdrop.Kind)
    }

    static func showcase() {
        let single = { note("B86C")! }
        func shoot(_ name: String, _ backdrop: Backdrop, overlay: ((NSRect) -> Void)? = nil) {
            render(name, rect: sceneRegion, backdrop: backdrop, overlay: overlay)
            for id in ["B86C", "4EF9"] {
                guard let c = note(id), let win = c.window, win.isVisible else { continue }
                let paper = c.sheetView.paperRect.offsetBy(dx: win.frame.minX, dy: win.frame.minY)
                let y0 = paper.minY + 30, h = paper.height - 30 - 50
                out("SAMPLE \(name) \(id)-left \(Int(paper.minX + 3)) \(Int(y0)) 7 \(Int(h))")
                out("SAMPLE \(name) \(id)-right \(Int(paper.maxX - 10)) \(Int(y0)) 7 \(Int(h))")
            }
        }
        var steps: [(Double, () -> Void)] = [
            (1.5, { shoot("overview-plain", .plain(NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1))) }),
        ]
        for kind in BusyBackdrop.Kind.allCases {
            steps.append((0.2, { shoot("overview-\(kind.rawValue)", .busy(kind)) }))
        }
        steps += [
            (0.3, {
                single().window?.orderFront(nil)
                single().expandBarAction()
                single().setChromeVisible(true)
            }),
            (0.8, { shoot("hover", .busy(.document)) }),
            (0.3, { single().curlHint(true) }),
            (0.6, { shoot("curl-hover", .busy(.document)) }),
            (0.3, {
                guard let w = single().window else { return }
                single().curlFollow(pointInWindow: NSPoint(x: w.frame.width * 0.45, y: w.frame.height * 0.32))
            }),
            (0.5, { shoot("curl-drag", .busy(.photo)) }),
            (0.3, {
                single().curlRelease()
                guard let top = note("4EF9"), let w = top.window else { return }
                top.curlFollow(pointInWindow: NSPoint(x: w.frame.width * 0.40, y: w.frame.height * 0.30))
            }),
            (0.6, { shoot("stack-peek", .busy(.document)) }),
            (0.3, { note("4EF9")?.curlRelease() }),
            (0.8, { shoot("palette", .busy(.document), overlay: { drawPalette(of: single(), in: $0) }) }),
            (0.3, {
                single().setChromeVisible(false)
                notes.first { $0.isDocked && $0.isStripVisible && $0.dockEdge == .top }?.expandFromDock(collapseAfter: 6)
            }),
            (1.2, { shoot("dock-expanded", .busy(.photo)) }),
            (0.3, { out("DONE") }),
        ]
        run(steps)
    }

    /// The palette as its popover shows it, above the palette button. (The
    /// popover is a system window of its own; a scripted run never opens it.)
    static func drawPalette(of c: NoteWindowController, in rect: NSRect) {
        guard let w = c.window, let button = findButton(in: w.contentView!, action: "showPalette:") else { return }
        let vc = PaletteViewController(note: c)
        vc.view.appearance = NoteWindowController.paperAppearance
        vc.refresh()
        vc.view.layoutSubtreeIfNeeded()
        var size = vc.view.fittingSize
        if size.width < 10 { size = vc.view.frame.size }
        vc.view.setFrameSize(size)
        vc.view.layoutSubtreeIfNeeded()
        guard let content = image(of: vc.view, scale: 2) else { return }
        let anchor = button.convert(button.bounds, to: nil).offsetBy(dx: w.frame.minX - rect.minX, dy: w.frame.minY - rect.minY)
        let arrow: CGFloat = 9
        let box = NSRect(x: anchor.midX - size.width / 2, y: anchor.maxY + arrow, width: size.width, height: size.height)
        let path = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
        path.move(to: NSPoint(x: anchor.midX - arrow, y: box.minY))
        path.line(to: NSPoint(x: anchor.midX, y: box.minY - arrow))
        path.line(to: NSPoint(x: anchor.midX + arrow, y: box.minY))
        path.close()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        NSColor(white: 0.965, alpha: 1).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.12).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        content.draw(in: box)
    }

    // MARK: - Offscreen drawing

    /// Draws our windows inside `rect` (screen points) offscreen, back to
    /// front over `backdrop`, as the screen would show them, and writes a PNG
    /// into $STICKYNOTES_SHOTS. Never reads the screen. The frosted material
    /// samples what lies behind the window, which offscreen drawing cannot:
    /// it is stood in for by the backdrop blurred (busy backdrops) or the
    /// plain backdrop slightly lightened, and the note's own wash is drawn
    /// over it as on screen. The real material also lightens what it blurs,
    /// so a busy render is a little harder to read than the screen. A
    /// curl's mask is applied as a clip; `overlay` draws last.
    static func render(_ name: String, rect: NSRect, backdrop: Backdrop, overlay: ((NSRect) -> Void)? = nil) {
        guard let dir = ProcessInfo.processInfo.environment["STICKYNOTES_SHOTS"] else { return }
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * scale),
                                         pixelsHigh: Int(rect.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = rect.size
        let bounds = NSRect(origin: .zero, size: rect.size)
        var background: NSImage?
        var frosted: NSImage?
        var material = NSColor.white
        switch backdrop {
        case .plain(let color):
            material = color.blended(withFraction: 0.12, of: .white) ?? .white
        case .busy(let kind):
            let view = BusyBackdrop(frame: bounds)
            view.kind = kind
            background = image(of: view, scale: scale)
            frosted = background.flatMap { blurred($0, radius: 20 * scale) }
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let background {
            background.draw(in: bounds)
        } else if case .plain(let color) = backdrop {
            color.setFill()
            bounds.fill()
        }
        let ctx = NSGraphicsContext.current!.cgContext
        let windows = NSApp.orderedWindows.reversed().filter {
            $0.isVisible && shownAlpha($0) > 0.01 && $0.frame.intersects(rect)
        }
        for w in windows {
            guard let view = w.contentView, let cache = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            let effects = allSubviews(of: view).compactMap { $0 as? NSVisualEffectView }.filter { !$0.isHidden }
            effects.forEach { $0.isHidden = true }
            view.cacheDisplay(in: view.bounds, to: cache)
            effects.forEach { $0.isHidden = false }
            let image = NSImage(size: view.bounds.size)
            image.addRepresentation(cache)
            let dest = NSRect(x: w.frame.minX - rect.minX, y: w.frame.minY - rect.minY,
                              width: w.frame.width, height: w.frame.height)
            NSGraphicsContext.saveGraphicsState()
            if w.hasShadow {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
                shadow.shadowBlurRadius = 12
                shadow.shadowOffset = NSSize(width: 0, height: -4)
                shadow.set()
            }
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.saveGState()
            clipToCurl(of: view, at: dest.origin, in: ctx)
            for fx in effects {
                let r = fx.convert(fx.bounds, to: nil).offsetBy(dx: dest.minX, dy: dest.minY)
                NSGraphicsContext.saveGraphicsState()
                Look.sheetPath(in: r).addClip()
                if let frosted { frosted.draw(in: bounds) } else { material.setFill(); r.fill() }
                NSGraphicsContext.restoreGraphicsState()
            }
            image.draw(in: dest, from: .zero, operation: .sourceOver, fraction: shownAlpha(w))
            ctx.restoreGState()
            ctx.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
        }
        overlay?(rect)
        NSGraphicsContext.restoreGraphicsState()
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        out("RENDERED \(url.path)")
    }

    /// A lifted corner hides the peeled part of the sheet with a layer mask,
    /// which offscreen drawing ignores: apply it as a clip instead.
    static func clipToCurl(of root: NSView, at origin: NSPoint, in ctx: CGContext) {
        for v in [root] + allSubviews(of: root) {
            guard let mask = v.layer?.mask as? CAShapeLayer, let path = mask.path else { continue }
            let at = v.convert(v.bounds, to: nil).origin
            let dx = origin.x + at.x + mask.frame.minX, dy = origin.y + at.y + mask.frame.minY
            ctx.translateBy(x: dx, y: dy)
            ctx.addPath(path)
            ctx.clip()
            ctx.translateBy(x: -dx, y: -dy)
            return
        }
    }

    static func image(of view: NSView, scale: CGFloat) -> NSImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                                         pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    static func blurred(_ image: NSImage, radius: CGFloat) -> NSImage? {
        guard let tiff = image.tiffRepresentation, let input = CIImage(data: tiff),
              let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(),
                                                                       kCIInputRadiusKey: radius]),
              let output = blur.outputImage,
              let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: cg, size: image.size)
    }

    static func allSubviews(of v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(allSubviews) }

    // MARK: - Spreading a stack out

    static var dimmer: NSWindow? { NSApp.windows.first { $0.contentView is DimView && $0.isVisible } }

    static func strips() -> [NoteWindowController] { notes.filter(\.isStripVisible) }

    /// Sheets shown as blank paper although nothing lies on them: the
    /// stuck state of a stack only partly docked.
    static func blankPages() -> [NoteWindowController] {
        notes.filter { c in
            guard c.window?.isVisible == true, c.isCovered else { return false }
            return !app.stackMembers(of: c).contains { $0 !== c && $0.window?.isVisible == true && rank($0) < rank(c) }
        }
    }

    /// Clicks the dimmed screen, as the pointer would.
    static func clickDimmer() {
        guard let w = dimmer, let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20),
                                                         modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: w.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: 1, pressure: 1) else {
            out("no dimmer to click"); return
        }
        w.sendEvent(e)
    }

    /// Clicks a note's header strip (left of its badge), as the pointer would.
    static func click(_ c: NoteWindowController) {
        guard let w = c.window else { return }
        let at = NSPoint(x: 60, y: w.frame.height - c.headerHeight / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            w.sendEvent(e)
        }
    }

    /// Presses Esc: the event goes through the app's event queue.
    static func pressEscape() {
        let window = NSApp.keyWindow ?? notes.first?.window
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window?.windowNumber ?? 0, context: nil,
                                       characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                       isARepeat: false, keyCode: 53) else { return }
        NSApp.postEvent(e, atStart: false)
    }

    /// Fixture: a copy of the latest notes file, written while stacks were
    /// fanned out by the earlier version (every note carries a `fanOut`
    /// mark; 0091 and 4EF9 were one stack docked at the top). Checks the
    /// stack comes back together and docked with nothing lost, then spreads
    /// it and puts it back every way there is; drags, tears and docks sheets
    /// out of the row; spreads a stack docked nowhere and one of eight
    /// sheets; checks what is saved meanwhile; renders into
    /// `$STICKYNOTES_SHOTS`. Quits when done.
    static func spread() {
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        let original = ((try? Data(contentsOf: AppEnvironment.current.notesFileURL))
            .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) }) ?? []
        let byID = Dictionary(original.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var stack: [NoteWindowController] = []          // back → front
        var resting: [String: NSRect] = [:]
        var picked: NoteWindowController?
        var open: [NoteWindowController] = []
        var many: [NoteWindowController] = []
        let lower = { (c: NoteWindowController) in String(c.id.prefix(4)) }
        let restingOK = { (members: [NoteWindowController]) -> Bool in
            members.allSatisfy { $0.window!.frame == resting[$0.id] }
        }
        func remember(_ members: [NoteWindowController]) {
            resting = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.window!.frame) })
        }
        /// Spread `members`' stack and check the row.
        func checkRow(_ label: String, _ members: [NoteWindowController], edge: DockEdge?) {
            let frames = members.map { $0.window!.frame }
            out("ROW \(label) \(zip(members, frames).map { "\(lower($0)) \(Int($1.minX)),\(Int($1.minY)) \(Int($1.width))x\(Int($1.height))" })")
            check("\(label)-all-shown", members.allSatisfy { $0.window?.isVisible == true && !$0.isCovered && $0.isSpread })
            check("\(label)-on-screen", frames.allSatisfy { visible.insetBy(dx: -0.5, dy: -0.5).contains($0) }, "\(frames)")
            let horizontal = edge?.runsHorizontally ?? true
            // Back sheet first; each keeps its title (top-left) in view.
            let ordered = horizontal ? zip(frames, frames.dropFirst()).allSatisfy { $0.minX < $1.minX }
                                     : zip(frames, frames.dropFirst()).allSatisfy { $0.maxY > $1.maxY }
            let exposed = horizontal ? zip(frames, frames.dropFirst()).map { $1.minX - $0.minX }.min() ?? 999
                                     : zip(frames, frames.dropFirst()).map { $0.maxY - $1.maxY }.min() ?? 999
            check("\(label)-titles-show", ordered && exposed >= 40, "exposed \(exposed)")
            switch edge {
            case .top?: check("\(label)-along-top", frames.allSatisfy { $0.maxY == visible.maxY })
            case .left?: check("\(label)-along-left", frames.allSatisfy { $0.minX == visible.minX })
            case .right?: check("\(label)-along-right", frames.allSatisfy { $0.maxX == visible.maxX })
            case .bottom?: check("\(label)-along-bottom", frames.allSatisfy { $0.minY == visible.minY })
            case nil: check("\(label)-one-row", Set(frames.map(\.maxY)).count == 1 || frames.contains { $0.maxY == visible.maxY })
            }
            check("\(label)-dimmed", dimmer != nil)
        }
        /// After the stack is put back: in place, `top` on top, docked or not.
        func checkBack(_ label: String, _ members: [NoteWindowController], top: NoteWindowController, docked: Bool) {
            check("\(label)-dim-gone", dimmer == nil && !app.isSpreading && members.allSatisfy { !$0.isSpread })
            check("\(label)-in-place", restingOK(members),
                  "\(members.map { "\(lower($0)) \($0.window!.frame) vs \(resting[$0.id] ?? .zero)" })")
            check("\(label)-one-stack", app.stackMembers(of: top).count == members.count)
            if docked {
                let s = strips().filter { members.contains($0) }
                check("\(label)-rolled-up", s.count == 1 && s.first === top && members.allSatisfy { $0.isDocked && $0.window?.isVisible == false },
                      "strips \(s.map(lower)) visible \(members.filter { $0.window?.isVisible == true }.map(lower))")
            } else {
                check("\(label)-top-sheet", app.stackFrontToBack(of: top).first === top,
                      "\(app.stackFrontToBack(of: top).map(lower))")
            }
        }
        run([
            (2.0, {
                // The file from the earlier fan-out, put back together.
                stack = app.stackFrontToBack(of: note("0091")!).reversed()
                out("LOADED \(notes.map { "\(lower($0)) \(Int($0.window!.frame.minX)),\(Int($0.window!.frame.minY)) docked \($0.isDocked) \($0.dockEdge)" })")
                check("legacy-stack", stack.map(lower) == ["0091", "4EF9"] && stack.allSatisfy { $0.isDocked && $0.dockEdge == .top },
                      "\(stack.map(lower))")
                check("legacy-one-strip", strips().count == 3 && strips().contains { stack.contains($0) }
                      && notes.allSatisfy { $0.window?.isVisible == false }, "strips \(strips().map(lower))")
                let b86c = note("B86C")!.window!.frame.origin, a4ce = note("A4CE")!.window!.frame.origin
                check("legacy-loners-stay", b86c == NSPoint(x: 493, y: 392) && a4ce == NSPoint(x: 1134, y: 255)
                      && note("A4CE")!.dockEdge == .right, "\(b86c) \(a4ce)")
                app.saveNow()
                let raw = (try? String(contentsOf: AppEnvironment.current.notesFileURL, encoding: .utf8)) ?? ""
                let saved = savedNotes()
                check("legacy-marks-dropped", !raw.contains("fanOut") && !original.isEmpty && original.allSatisfy { $0.fanOut != nil })
                // The same text in the same fonts and inks (the RTF is written anew).
                let same = { (a: NoteData, b: NoteData) -> Bool in
                    guard let x = decode(a.rtfBase64), let y = decode(b.rtfBase64) else { return false }
                    return x.string == y.string && runs(x) == runs(y) && a.text == b.text && a.background == b.background
                        && a.width == b.width && a.height == b.height && a.backgroundImage == b.backgroundImage
                        && a.opacity == b.opacity && a.barCollapsed == b.barCollapsed
                }
                check("legacy-content-kept", saved.count == original.count && saved.allSatisfy { n in
                    byID[n.id].map { same($0, n) } ?? false
                }, "\(saved.filter { n in !(byID[n.id].map { same($0, n) } ?? false) }.map { lower(note($0.id)!) })")
                render("spread-1-docked", rect: sceneRegion, backdrop: .plain(light))
                stack.last?.expandFromDock()
            }),
            (0.9, {
                remember(stack)
                app.spreadStack(from: stack.last!)
            }),
            (0.6, {
                checkRow("docked", stack, edge: .top)
                check("docked-no-strip", strips().count == 2 && stack.allSatisfy { !$0.isStripVisible })
                check("docked-badge-reads-back", stack.allSatisfy { !$0.stackBadge.isHidden && $0.stackBadge.title.contains("收回") })
                // Saved meanwhile: where the sheets rest, still docked.
                app.saveNow()
                let saved = savedNotes()
                check("spread-saved-as-resting", stack.allSatisfy { c in
                    saved.first { $0.id == c.id }.map { $0.frame == resting[c.id]! && $0.docked == true } ?? false
                })
                render("spread-2-open", rect: sceneRegion, backdrop: .plain(light))
                picked = stack[0]
                click(picked!)
            }),
            (2.5, {
                // Nothing rolls up while it is spread.
                check("spread-stays-out", stack.allSatisfy { $0.window?.isVisible == true && $0.isSpread } && dimmer != nil)
                clickDimmer()
            }),
            (1.2, {
                checkBack("dimmer-click", stack, top: picked!, docked: true)
                render("spread-3-back", rect: sceneRegion, backdrop: .plain(light))
                stack = app.stackFrontToBack(of: picked!).reversed()
                stack.last?.expandFromDock()
            }),
            (0.9, {
                remember(stack)
                app.spreadStack(from: stack.last!)
            }),
            (0.6, { pressEscape() }),
            (1.2, {
                checkBack("escape", stack, top: stack.last!, docked: true)
                stack.last?.expandFromDock()
            }),
            (0.9, { app.spreadStack(from: stack.last!) }),
            (0.6, { app.toggleSpread(nil) }),
            (1.2, {
                checkBack("toggle", stack, top: stack.last!, docked: true)
                stack.last?.expandFromDock()
            }),
            (0.9, { app.spreadStack(from: stack.last!) }),
            (0.6, { stack[0].stackBadge.performClick(nil) }),
            (1.2, {
                checkBack("badge", stack, top: stack.last!, docked: true)
                // Drag one out of the row: one is left, so the spread ends.
                stack.last?.expandFromDock()
            }),
            (0.9, { app.spreadStack(from: stack.last!) }),
            (0.6, {
                let out0 = stack[0]
                out0.window!.setFrameOrigin(NSPoint(x: visible.midX - 150, y: visible.minY + 120))
                app.finishDrag(of: out0, wholeStack: false)
            }),
            (1.2, {
                let left = stack[1], away = stack[0]
                check("drag-out-ends", !app.isSpreading && dimmer == nil)
                check("drag-out-stays", !away.isDocked && away.window?.isVisible == true
                      && away.window!.frame.minY == visible.minY + 120 && app.stackMembers(of: away).count == 1)
                check("drag-out-rest-rolls-up", left.isStripVisible && left.isDocked && strips().count == 3,
                      "strips \(strips().map(lower))")
                // A stack docked nowhere: the loners brought out and piled.
                let b = note("B86C")!, a = note("A4CE")!
                b.expandFromDock(); a.expandFromDock()
            }),
            (0.9, {
                let b = note("B86C")!, away = stack[0]
                b.window!.setFrameOrigin(NSPoint(x: away.window!.frame.minX + 30, y: away.window!.frame.minY + 20))
                app.finishDrag(of: b, wholeStack: false)
            }),
            (0.5, {
                let a = note("A4CE")!, away = stack[0]
                a.window!.setFrameOrigin(NSPoint(x: away.window!.frame.minX + 30, y: away.window!.frame.minY + 20))
                app.finishDrag(of: a, wholeStack: false)
            }),
            (0.8, {
                open = app.stackFrontToBack(of: stack[0]).reversed()
                out("OPEN \(open.map(lower)) \(open.map { $0.window!.frame })")
                check("open-stack", open.count == 3 && open.allSatisfy { !$0.isDocked })
                remember(open)
                app.spreadStack(from: open.last!)
            }),
            (0.6, {
                checkRow("open", open, edge: nil)
                picked = open[1]
                click(picked!)
                pressEscape()
            }),
            (1.0, {
                checkBack("open-escape", open, top: picked!, docked: false)
                open = app.stackFrontToBack(of: picked!).reversed()
                remember(open)
                app.spreadStack(from: open.last!)
            }),
            (0.6, {
                // Torn off in the row: two are left and stay spread.
                open[0].tearOff()
            }),
            (0.9, {
                let rest = Array(open.dropFirst())
                check("tear-leaves-row", app.isSpreading && rest.allSatisfy(\.isSpread)
                      && app.controllers.count == original.count - 1 + 8 * 0)
                // Pushed against the left edge of the screen: it docks there
                // and leaves the row; one is left and goes back.
                let c = rest[0]
                c.window!.setFrameOrigin(NSPoint(x: visible.minX - 4, y: visible.midY - 330))
                app.finishDrag(of: c, wholeStack: false)
            }),
            (1.6, {
                let rest = Array(open.dropFirst())
                check("dock-leaves-row", !app.isSpreading && rest[0].isDocked && rest[0].dockEdge == .left
                      && rest[1].window!.frame == resting[rest[1].id]!,
                      "spreading \(app.isSpreading) docked \(rest[0].isDocked) \(rest[0].dockEdge) \(rest.map { $0.window!.frame }) resting \(resting[rest[1].id] ?? .zero)")
                // Eight sheets in the middle of the screen.
                app.newNote(nil)
                let base = notes.first { $0.plainText.isEmpty && !$0.isDocked }!
                many = [base]
                for _ in 0..<7 { app.newNote(stackedOn: many.last!) }
            }),
            (1.0, {
                many = app.stackFrontToBack(of: many[0]).reversed()
                remember(many)
                app.spreadStack(from: many.last!)
            }),
            (0.6, {
                checkRow("eight", many, edge: nil)
                app.toggleSpread(nil)
            }),
            (1.0, {
                checkBack("eight", many, top: many.last!, docked: false)
                // The docked stack again: pushed against the top edge as a
                // whole after being put back, it rolls up into one strip.
                stack = app.stackFrontToBack(of: stack[1]).reversed()
                stack.last?.expandFromDock()
            }),
            (0.9, {
                for c in stack { c.window!.setFrameOrigin(NSPoint(x: c.window!.frame.minX + 40, y: visible.maxY - c.window!.frame.height + 3)) }
                app.finishDrag(of: stack.last!, wholeStack: true)
            }),
            (2.6, {
                let s = strips().filter { stack.contains($0) }
                check("push-again-one-strip", s.count == 1 && stack.allSatisfy { $0.isDocked && $0.window?.isVisible == false }
                      && blankPages().isEmpty, "strips \(s.map(lower)) blank \(blankPages().map(lower))")
                app.saveNow()
                let raw = (try? String(contentsOf: AppEnvironment.current.notesFileURL, encoding: .utf8)) ?? ""
                check("never-writes-marks", !raw.contains("fanOut"))
                check("nothing-lost", original.allSatisfy { n in notes.contains { $0.id == n.id } || n.id.hasPrefix(open[0].id) },
                      "\(notes.map(lower))")
                // A smaller sheet dropped onto the docked stack rolled out:
                // it docks with it, and the stack rolls up into one strip.
                stack.last?.expandFromDock()
            }),
            (0.9, {
                let small = notes.first { $0.window?.isVisible == true && !$0.isDocked && $0.plainText.isEmpty }!
                let top = app.stackFrontToBack(of: stack[0]).first!.window!.frame
                out("PILE \(lower(small)) \(small.window!.frame.size) onto \(top.size)")
                small.window!.setFrameOrigin(NSPoint(x: top.minX + 10, y: top.maxY - small.window!.frame.height - 10))
                app.finishDrag(of: small, wholeStack: false)
                stack.append(small)
            }),
            (2.8, {
                let s = strips().filter { stack.contains($0) }
                check("pile-onto-docked-one-strip", s.count == 1 && stack.allSatisfy { $0.isDocked && $0.window?.isVisible == false }
                      && app.stackMembers(of: stack[0]).count == stack.count && blankPages().isEmpty,
                      "strips \(s.map(lower)) visible \(stack.filter { $0.window?.isVisible == true }.map(lower)) docked \(stack.map(\.isDocked))")
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ])
    }

    /// Drags `c` (its header with `whole`) to `origin` and lets go.
    static func drop(_ c: NoteWindowController, at origin: NSPoint, whole: Bool = false) {
        c.window!.setFrameOrigin(origin)
        app.finishDrag(of: c, wholeStack: whole)
    }

    static func spreadShots() {
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        var stack: [NoteWindowController] = []
        run([
            (2.0, { note("B86C")!.expandFromDock(); note("A4CE")!.expandFromDock() }),
            (0.9, { note("0091")!.expandFromDock(); note("4EF9")!.expandFromDock() }),
            (0.9, {
                let base = app.stackFrontToBack(of: note("0091")!).first!.window!.frame.origin
                drop(note("B86C")!, at: NSPoint(x: base.x + 20, y: base.y - 20))
            }),
            (0.6, {
                let base = app.stackFrontToBack(of: note("0091")!).first!.window!.frame.origin
                drop(note("A4CE")!, at: NSPoint(x: base.x + 20, y: base.y - 20))
            }),
            (2.8, {
                stack = app.stackFrontToBack(of: note("0091")!).reversed()
                check("shots-one-docked-stack", stack.count == 4 && stack.allSatisfy { $0.isDocked && $0.window?.isVisible == false }
                      && strips().filter { stack.contains($0) }.count == 1)
                render("spread-shots-1-docked", rect: sceneRegion, backdrop: .plain(light))
                app.spreadStack(from: stack.last!)
            }),
            (0.8, {
                checkRowShot(stack)
                click(stack[1])
                render("spread-shots-2-open", rect: sceneRegion, backdrop: .plain(light))
                clickDimmer()
            }),
            (1.3, {
                let s = strips().filter { stack.contains($0) }
                check("shots-back-rolled-up", s.count == 1 && s.first === stack[1] && dimmer == nil)
                render("spread-shots-3-back", rect: sceneRegion, backdrop: .plain(light))
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ])
    }

    static func checkRowShot(_ stack: [NoteWindowController]) {
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let frames = stack.map { $0.window!.frame }
        out("ROW shots \(frames)")
        check("shots-row", frames.allSatisfy { $0.maxY == visible.maxY && visible.contains($0) }
              && stack.allSatisfy { $0.window?.isVisible == true && !$0.isCovered } && dimmer != nil)
    }

    /// Fixture: a copy of the latest notes file (as `spread`).
    static func stackSize() {
        let light = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
        let pictures = ProcessInfo.processInfo.environment["STICKYNOTES_PICTURES_DIR"] ?? ""
        let b = { note("B86C")! }, a = { note("A4CE")! }
        var small = NSSize.zero, big = NSSize.zero
        var docked: [NoteWindowController] = []
        // The picture covers the whole paper (lifted a little in a stack).
        let fills = { (c: NoteWindowController) -> Bool in
            c.window?.contentView?.layoutSubtreeIfNeeded()
            return c.showsPicture && c.glassTint.frame == c.sheetView.paperRect && c.sheetView.frame.size == c.window!.frame.size
                && c.sheetView.paperRect.width == c.window!.frame.width
        }
        let lower = { (c: NoteWindowController) in String(c.id.prefix(4)) }
        run([
            (2.0, { b().expandFromDock(); a().expandFromDock() }),
            (0.9, { drop(b(), at: NSPoint(x: 120, y: 330), whole: true) }),
            (0.5, { drop(a(), at: NSPoint(x: 760, y: 250), whole: true) }),
            (0.6, {
                check("loners-in-the-open", !b().isDocked && !a().isDocked)
                // The small one: a picture, and made smaller from its grip.
                do { try b().setPicture(from: URL(fileURLWithPath: pictures + "/mid.jpg")) } catch { out("picture: \(error)") }
                let frames = b().beginResize()
                for (w, f) in zip(frames.map(\.0), StackLayout.resized(frames.map(\.1), dx: -65, dy: 150, minimum: b().window!.minSize)) {
                    w.setFrame(f, display: true)
                }
                b().endResize()
            }),
            (0.6, {
                small = b().window!.frame.size
                big = a().window!.frame.size
                out("SIZES small \(small) big \(big)")
                check("one-big-one-small", small.width < big.width - 40 && small.height < big.height - 100)
                render("size-1-before", rect: sceneRegion, backdrop: .plain(light))
                drop(b(), at: NSPoint(x: a().window!.frame.minX + 25, y: a().window!.frame.minY + 60))
            }),
            (0.8, {
                let pad = app.stackFrontToBack(of: a())
                check("piled-takes-stack-size", b().window!.frame == a().window!.frame && pad.count == 2 && pad.first === b(),
                      "\(b().window!.frame) vs \(a().window!.frame)")
                check("target-keeps-its-size", a().window!.frame.size == big)
                check("picture-fills", fills(b()))
                render("size-2-stacked", rect: sceneRegion, backdrop: .plain(light))
                app.saveNow()
                let saved = savedNotes().first { $0.id == b().id }
                check("saved-at-stack-size", saved.map { $0.width == Double(big.width) && $0.height == Double(big.height) } ?? false)
                let raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: AppEnvironment.current.notesFileURL))) as? [[String: Any]] ?? []
                let keys = Set(raw.flatMap(\.keys))
                check("no-new-fields", keys.isSubset(of: ["id", "rtfBase64", "x", "y", "width", "height", "background", "opacity",
                                                          "barCollapsed", "decorations", "docked", "dockEdge", "text",
                                                          "backgroundImage", "backgroundImageVeil"]), "\(keys)")
                // Dragged out by its body: its own size again.
                drop(b(), at: NSPoint(x: 120, y: 300))
            }),
            (0.8, {
                let f = b().window!.frame
                check("dragged-out-own-size", f.size == small && f.minX == 120 && f.maxY == 300 + big.height, "\(f)")
                check("dragged-out-alone", app.stackMembers(of: b()).count == 1 && app.stackMembers(of: a()).count == 1)
                check("picture-fills-after", fills(b()))
                render("size-3-out", rect: sceneRegion, backdrop: .plain(light))
                // The small one piled onto the big one by its header.
                drop(b(), at: NSPoint(x: a().window!.frame.minX + 30, y: a().window!.frame.minY + 100), whole: true)
            }),
            (0.8, {
                check("header-pile-takes-stack-size", b().window!.frame == a().window!.frame && a().window!.frame.size == big)
                drop(b(), at: NSPoint(x: 120, y: 300))
            }),
            (0.8, {
                check("header-piled-gets-own-back", a().window!.frame.size == big && b().window!.frame.size == small)
                // A docked stack: the small one dropped onto it, rolled out.
                let leader = strips().first { $0.id.hasPrefix("0091") || $0.id.hasPrefix("4EF9") }
                leader?.expandFromDock()
            }),
            (0.9, {
                docked = app.stackFrontToBack(of: note("0091")!)
                let top = docked.first!.window!.frame
                drop(b(), at: NSPoint(x: top.minX + 30, y: top.minY - 30))
            }),
            (0.6, {
                let target = docked.first!.window!.frame
                docked = app.stackFrontToBack(of: note("0091")!)
                check("docked-pile", docked.count == 3 && docked.first === b() && b().isDocked && b().dockEdge == .top
                      && b().window!.frame == target, "\(docked.map(lower)) \(b().window!.frame) vs \(target)")
                check("docked-picture-fills", fills(b()))
            }),
            (2.6, {
                let s = strips().filter { docked.contains($0) }
                check("docked-pile-one-strip", s.count == 1 && s.first === b() && docked.allSatisfy { $0.window?.isVisible == false }
                      && blankPages().isEmpty, "strips \(s.map(lower)) visible \(docked.filter { $0.window?.isVisible == true }.map(lower))")
                b().expandFromDock()
            }),
            (0.9, {
                check("docked-pile-rolls-out", docked.allSatisfy { $0.window?.isVisible == true }
                      && app.stackMembers(of: b()).count == 3 && !b().isCovered && b().window!.frame.maxY == (NSScreen.main ?? NSScreen.screens[0]).visibleFrame.maxY)
                drop(b(), at: NSPoint(x: 1120, y: 100))
            }),
            (2.6, {
                let rest = docked.filter { $0 !== b() }
                let s = strips().filter { rest.contains($0) }
                check("out-of-docked-own-size", b().window!.frame.size == small && !b().isDocked)
                check("rest-rolls-up", s.count == 1 && rest.allSatisfy { $0.window?.isVisible == false } && blankPages().isEmpty,
                      "strips \(s.map(lower))")
                app.saveNow()
                check("sizes-saved", savedNotes().first { $0.id == b().id }.map { $0.width == Double(small.width) } ?? false)
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ])
    }

    /// Drops that change a sheet's size: the window takes the new size in
    /// one step. Resized on every frame of the glide instead, the whole sheet
    /// was laid out and redrawn each frame and the drop stuttered.
    static func dropResize() {
        let b = { note("B86C")! }, a = { note("A4CE")! }
        var small = NSSize.zero, big = NSSize.zero
        var resizes = 0
        var observer: NSObjectProtocol?
        var started = 0.0
        let cpu = { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        /// Drops `b` at `origin`, counting its window's resizes until it settles.
        func counted(_ label: String, _ origin: NSPoint, whole: Bool = false) {
            resizes = 0
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: b().window,
                                                              queue: nil) { _ in resizes += 1 }
            started = cpu()
            drop(b(), at: origin, whole: whole)
            out(String(format: "MEASURE drop %@ main-thread %.1f ms (drop call)", label, cpu() - started))
        }
        let settled = { (label: String) in
            check("\(label)-one-resize", resizes <= 1, "\(resizes) resizes")
        }
        run([
            (2.0, { b().expandFromDock(); a().expandFromDock() }),
            (0.9, { drop(b(), at: NSPoint(x: 120, y: 330), whole: true) }),
            (0.5, { drop(a(), at: NSPoint(x: 760, y: 250), whole: true) }),
            (0.6, {
                let frames = b().beginResize()
                for (w, f) in zip(frames.map(\.0), StackLayout.resized(frames.map(\.1), dx: -65, dy: 150, minimum: b().window!.minSize)) {
                    w.setFrame(f, display: true)
                }
                b().endResize()
            }),
            (0.6, {
                small = b().window!.frame.size
                big = a().window!.frame.size
                check("sizes-differ", small.width < big.width - 40, "\(small) \(big)")
                counted("pile", NSPoint(x: a().window!.frame.minX + 25, y: a().window!.frame.minY + 60))
            }),
            (0.8, {
                settled("pile")
                check("pile-takes-stack-size", b().window!.frame == a().window!.frame && app.stackMembers(of: a()).count == 2,
                      "\(b().window!.frame) vs \(a().window!.frame)")
                counted("out", NSPoint(x: 120, y: 300))
            }),
            (0.8, {
                settled("out")
                let f = b().window!.frame
                check("out-own-size", f.size == small && f.minX == 120 && f.maxY == 300 + big.height, "\(f)")
                counted("header-pile", NSPoint(x: a().window!.frame.minX + 30, y: a().window!.frame.minY + 100), whole: true)
            }),
            (0.8, {
                settled("header-pile")
                check("header-pile-takes-stack-size", b().window!.frame == a().window!.frame && a().window!.frame.size == big)
                counted("out-again", NSPoint(x: 120, y: 300))
            }),
            (0.8, {
                settled("out-again")
                check("out-again-own-size", b().window!.frame.size == small && a().window!.frame.size == big)
                strips().first { $0.id.hasPrefix("0091") || $0.id.hasPrefix("4EF9") }?.expandFromDock()
            }),
            (0.9, {
                let top = app.stackFrontToBack(of: note("0091")!).first!.window!.frame
                counted("docked-pile", NSPoint(x: top.minX + 30, y: top.minY - 30))
            }),
            (0.6, {
                settled("docked-pile")
                let pad = app.stackFrontToBack(of: note("0091")!)
                check("docked-pile-takes-stack", pad.count == 3 && pad.first === b() && b().isDocked
                      && b().window!.frame == pad[1].window!.frame, "\(b().window!.frame) vs \(pad[1].window!.frame)")
                if let observer { NotificationCenter.default.removeObserver(observer) }
                out("DONE")
            }),
            (0.3, { NSApp.terminate(nil) }),
        ])
    }

    /// Every note's text, saved after loading, after switching the system
    /// font off and on, and after edits made on screen, must carry exactly
    /// the fonts, inks and strike-throughs it was loaded with (or the ones
    /// the edit chose).
    static func roundTrip() {
        // The file as launched: every later save must carry the same text.
        let original = ((try? Data(contentsOf: AppEnvironment.current.notesFileURL))
            .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) } ?? [])
            .reduce(into: [String: String]()) { $0[$1.id] = $1.rtfBase64 }
        func compare(_ stage: String) {
            for c in app.controllers.sorted(by: { $0.id < $1.id }) {
                guard let before = original[c.id].flatMap(decode), let after = decode(c.noteData.rtfBase64) else {
                    check("\(stage)-\(c.id.prefix(4))", false, "undecodable"); continue
                }
                let a = runs(before), b = runs(after)
                check("\(stage)-\(c.id.prefix(4))", before.string == after.string && a == b,
                      "\(a.count) vs \(b.count) runs; first diff \(zip(a, b).first { $0 != $1 }.map { "\($0) / \($1)" } ?? "-")")
            }
        }
        let toggle = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let startFont = Look.showsSystemFont
        run([
            (1.0, { compare("load") }),
            (0.4, { app.toggleSystemFont(toggle) }),
            (0.8, { compare("system-font-\(Look.showsSystemFont)") }),
            (0.4, { app.toggleSystemFont(toggle) }),
            (0.8, {
                compare("system-font-\(Look.showsSystemFont)")
                check("system-font-back", Look.showsSystemFont == startFont)
            }),
            (0.6, {
                app.saveNow()
                let saved = ((try? Data(contentsOf: AppEnvironment.current.notesFileURL))
                    .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) }) ?? []
                check("file-after-reopening", saved.count == original.count && saved.allSatisfy { n in
                    guard let a = original[n.id].flatMap(decode), let b = decode(n.rtfBase64) else { return false }
                    return a.string == b.string && runs(a) == runs(b)
                })
            }),
            // Edits made on screen are stored in the note's own font and inks.
            (0.3, {
                guard let c = app.controllers.first(where: { $0.id.hasPrefix("B86C") }),
                      let tv = c.textView, let storage = tv.textStorage,
                      let before = original[c.id].flatMap(decode) else { check("edit-note", false); out("DONE"); return }
                let last = runs(before).last ?? ""
                tv.setSelectedRange(NSRange(location: storage.length, length: 0))
                tv.insertText("新加 abc", replacementRange: tv.selectedRange())
                let typed = decode(c.noteData.rtfBase64).map { Array(runs($0).suffix(6)) } ?? []
                check("typed-in-own-font", typed.count == 6 && typed.allSatisfy { $0 == last }, "\(typed.first ?? "-") vs \(last)")
                let firstItem = (storage.string as NSString).range(of: "☐").location
                _ = tv.toggleCheckbox(at: firstItem)
                let checked = decode(c.noteData.rtfBase64)
                let ink = (checked?.attribute(.foregroundColor, at: firstItem + 3, effectiveRange: nil) as? NSColor)
                check("checked-ink-stored", ink?.isClose(to: Palette.checkedText, tolerance: 0.004) == true, "\(String(describing: ink))")
                _ = tv.toggleCheckbox(at: firstItem)
                let unchecked = decode(c.noteData.rtfBase64)
                let back = (unchecked?.attribute(.foregroundColor, at: firstItem + 3, effectiveRange: nil) as? NSColor)
                check("unchecked-ink-stored", back?.isClose(to: Palette.defaultText, tolerance: 0.004) == true, "\(String(describing: back))")
                // An ink picked from the palette is stored as picked and
                // shown as the note shows that ink.
                let item = NSRange(location: firstItem + 2, length: 4)
                tv.setSelectedRange(item)
                c.applyTextColor(Palette.inkPresets[3].color)          // 陶红
                let red = decode(c.noteData.rtfBase64)?.attribute(.foregroundColor, at: item.location, effectiveRange: nil) as? NSColor
                let redShown = storage.attribute(.foregroundColor, at: item.location, effectiveRange: nil) as? NSColor
                check("picked-ink-stored", red?.isClose(to: Palette.inkPresets[3].color, tolerance: 0.004) == true
                      && redShown?.isClose(to: Palette.inkPresets[3].color, tolerance: 0.004) == true)
                c.applyTextColor(Palette.inkPresets[0].color)          // 墨, the default ink
                let ink0 = decode(c.noteData.rtfBase64)?.attribute(.foregroundColor, at: item.location, effectiveRange: nil) as? NSColor
                let ink0Shown = storage.attribute(.foregroundColor, at: item.location, effectiveRange: nil) as? NSColor
                check("default-ink-shown-near-black", ink0?.isClose(to: Palette.defaultText, tolerance: 0.004) == true
                      && ink0Shown?.isClose(to: Look.ink, tolerance: 0.004) == true)
                out("DONE")
            }),
        ])
    }

    /// Decoded the way a note's text storage holds it: with the text
    /// system's usual font fix-ups (e.g. ☐ drawn from a symbol font), which
    /// every version of the app applies on loading.
    static func decode(_ base64: String) -> NSAttributedString? {
        guard let data = Data(base64Encoded: base64),
              let s = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
        let m = NSMutableAttributedString(attributedString: s)
        m.fixAttributes(in: NSRange(location: 0, length: m.length))
        return m
    }

    /// Per character: font, size, ink and strike-through, as comparable text.
    static func runs(_ s: NSAttributedString) -> [String] {
        var result: [String] = []
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { attrs, range, _ in
            let f = attrs[.font] as? NSFont
            let c = (attrs[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
            let color = c.map { String(format: "%.3f,%.3f,%.3f", $0.redComponent, $0.greenComponent, $0.blueComponent) } ?? "-"
            let strike = (attrs[.strikethroughStyle] as? Int) ?? 0
            let p = attrs[.paragraphStyle] as? NSParagraphStyle
            // Item indents and spacing are left out: the app re-derives them
            // from the fonts on every load (`Checklist.normalizeParagraphs`).
            let para = p.map { "lh\($0.lineHeightMultiple) ls\($0.lineSpacing) a\($0.alignment.rawValue)" } ?? "-"
            for _ in 0..<range.length {
                result.append("\(f?.fontName ?? "-") \(f?.pointSize ?? 0) \(color) s\(strike) \(para)")
            }
        }
        return result
    }

    // MARK: - Self test

    static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out("CHECK \(name) \(ok ? "ok" : "FAIL") \(ok ? "" : detail())")
    }

    static var app: AppDelegate { NSApp.delegate as! AppDelegate }

    /// Front-to-back rank of on-screen windows (0 = front).
    static func rank(_ c: NoteWindowController) -> Int {
        let numbers = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
        return c.window.flatMap { numbers.firstIndex(of: $0.windowNumber) } ?? Int.max
    }

    /// The stored font of the first character (the note may show another).
    static func storedFont(_ c: NoteWindowController) -> NSFont? {
        guard let storage = c.textView.textStorage, storage.length > 0 else { return nil }
        return c.display.toStored(storage).attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    }

    static func isBold(_ c: NoteWindowController) -> Bool {
        guard let font = storedFont(c) else { return false }
        return NSFontManager.shared.traits(of: font).contains(.boldFontMask)
    }

    static func fontName(_ c: NoteWindowController) -> String { storedFont(c)?.fontName ?? "-" }

    /// Rewrites notes.json in place, the way a simple script would.
    static func editOutside(_ change: (inout [[String: Any]]) -> Void) {
        let url = AppEnvironment.current.notesFileURL
        guard let data = try? Data(contentsOf: url),
              var notes = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        change(&notes)
        try? JSONSerialization.data(withJSONObject: notes).write(to: url)
    }

    static func selfTest() {
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        var lone: NoteWindowController!
        var fresh: NoteWindowController?
        var pad: [NoteWindowController] = []
        var orderBeforeDock: [String] = []
        var restored: NoteWindowController!
        var bold = false
        var steps: [String] = []
        let marker = "测试撕页"
        run([
            (2.0, {
                lone = note("B86CCD96")
                let top = note("4EF9AF1B")!
                check("stack-badge", app.stackMembers(of: top).count == 3 && !top.stackBadge.isHidden)
                app.newNote(stackedOn: lone)
                fresh = notes.first { $0.window?.frame.origin == lone.window?.frame.origin && $0 !== lone }
                check("new-on-stack", fresh != nil && app.stackMembers(of: lone).count == 2)
            }),
            (0.8, {
                fresh?.textView.insertText(marker, replacementRange: NSRange(location: 0, length: 0))
                fresh?.tearOff()
            }),
            (0.9, {
                check("tear-off", app.stackMembers(of: lone).count == 1 && !notes.contains { $0.plainText == marker })
                app.restoreTornNote(nil)
            }),
            (0.9, {
                let restored = notes.first { $0.plainText == marker }
                check("restore-torn", restored != nil && app.stackMembers(of: lone).count == 2)
                // Pile the 2-sheet stack onto the 3-sheet stack by its header.
                let target = note("4EF9AF1B")!.window!.frame.origin
                let group = app.stackMembers(of: lone)
                for c in group { c.window!.setFrameOrigin(NSPoint(x: target.x + 40, y: target.y - 30)) }
                let front = group.min { rank($0) < rank($1) }!
                app.finishDrag(of: front, wholeStack: true)
            }),
            (0.6, {
                pad = app.stackMembers(of: lone)
                let movedFront = pad.filter { $0 === lone || $0.plainText == marker }.map(rank).max() ?? Int.max
                check("pile-onto-stack", pad.count == 5)
                check("pile-goes-on-top", movedFront < rank(note("4EF9AF1B")!), "ranks \(pad.map(rank))")
                // Only the top sheet shows its text; the rest are blank paper.
                let shown = pad.filter { $0.textView.enclosingScrollView?.isHidden == false }
                check("covered-sheets-blank", shown.count == 1 && shown.first.map(rank) == pad.map(rank).min(),
                      "\(shown.count) shown")
                // Dock the whole pad at the top edge.
                orderBeforeDock = pad.sorted { rank($0) > rank($1) }.map(\.id)
                let topY = visible.maxY
                for c in pad { c.window!.setFrameOrigin(NSPoint(x: 600, y: topY - c.window!.frame.height - 3)) }
                let front = pad.min { rank($0) < rank($1) }!
                app.finishDrag(of: front, wholeStack: true)
            }),
            (0.5, {
                check("dock-group", pad.allSatisfy { $0.isDocked && $0.dockEdge == .top }, "\(pad.map(\.isDocked))")
            }),
            (2.6, {
                let strips = pad.filter(\.isStripVisible)
                check("one-strip", strips.count == 1, "strips \(strips.count)")
                check("strip-is-top-sheet", strips.first?.id == orderBeforeDock.last)
                check("sheets-tucked", pad.allSatisfy { $0.window?.isVisible == false })
                check("strip-label", strips.first.map { $0.shutterView?.title == Checklist.title(of: $0.plainText) } ?? false)
                strips.first?.expandFromDock()
            }),
            (0.8, {
                let order = pad.sorted { rank($0) > rank($1) }.map(\.id)
                check("expand-all", pad.allSatisfy { $0.window?.isVisible == true })
                check("expand-keeps-order", order == orderBeforeDock, "\(order) vs \(orderBeforeDock)")
                let bottom = app.stackFrontToBack(of: lone).last!
                app.bringToTop(bottom)
                check("switch-sheet", app.stackFrontToBack(of: lone).first === bottom)
                check("raised-sheet-shows", !bottom.isCovered && bottom.textView.enclosingScrollView?.isHidden == false
                      && pad.filter { $0 !== bottom }.allSatisfy(\.isCovered))
                // Push the pad past the left edge of the screen: it docks there.
                for c in pad { c.window!.setFrameOrigin(NSPoint(x: visible.minX - 6, y: visible.minY + 120)) }
                let front = pad.min { rank($0) < rank($1) }!
                app.finishDrag(of: front, wholeStack: true)
            }),
            (0.5, {
                check("dock-left", pad.allSatisfy { $0.isDocked && $0.dockEdge == .left
                                                    && $0.window!.frame.minX == visible.minX },
                      "\(pad.map { ($0.dockEdge, $0.window!.frame.minX) })")
            }),
            (2.6, {
                let strips = pad.filter(\.isStripVisible)
                let strip = strips.first?.shutterWindow?.frame ?? .zero
                check("left-strip", strips.count == 1 && strip.minX == visible.minX
                      && strip.width == Look.stripThickness && pad.allSatisfy { $0.window?.isVisible == false },
                      "strips \(strips.count) \(strip)")
                strips.first?.expandFromDock()
            }),
            (0.8, {
                check("left-expand", pad.allSatisfy { $0.window?.isVisible == true && $0.window!.frame.minX == visible.minX })
                // Pull it back into the open: no longer docked anywhere.
                for c in pad { c.window!.setFrameOrigin(NSPoint(x: visible.midX - 150, y: visible.midY - 250)) }
                let front = pad.min { rank($0) < rank($1) }!
                app.finishDrag(of: front, wholeStack: true)
            }),
            (0.6, {
                check("undock", pad.allSatisfy { !$0.isDocked })
                app.saveNow()
                let saved = (try? Data(contentsOf: AppEnvironment.current.notesFileURL))
                    .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) } ?? []
                check("saved-undocked", saved.filter { s in pad.contains { $0.id == s.id } }.allSatisfy { $0.docked == false })
                // Formatting is undoable (each step is its own event, like a user's).
                restored = notes.first { $0.plainText == marker }
                restored.window?.makeKeyAndOrderFront(nil)
                restored.textView.selectAll(nil)
                restored.toggleBoldAction()
            }),
            (0.2, {
                bold = isBold(restored)
                restored.textView.undoManager?.undo()
            }),
            (0.2, {
                check("bold-undo", bold && !isBold(restored), "bold \(bold) font \(fontName(restored))")
                restored.textView.selectAll(nil)
                restored.toggleChecklistAction()
            }),
            (0.2, {
                steps.append(restored.textView.string)
                restored.textView.toggleCheckbox(at: 0)
            }),
            (0.2, {
                steps.append(restored.textView.string)
                restored.textView.undoManager?.undo()
            }),
            (0.2, {
                steps.append(restored.textView.string)
                restored.textView.undoManager?.undo()
            }),
            (0.2, {
                steps.append(restored.textView.string)
                let p = Checklist.uncheckedPrefix
                check("checklist", steps == [p + marker, "☑ " + marker, p + marker, marker], "\(steps)")
                lone.archiveNoteAction(nil)
            }),
            (0.6, {
                let folder = AppEnvironment.current.archiveDirectory
                let files = (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []
                check("archive", files.contains { $0.hasSuffix(".png") } && files.contains { $0.hasSuffix(".txt") }
                      && files.contains { $0.hasSuffix(".md") }, "\(files)")
                // Another tool rewrites notes.json in place while we run.
                editOutside { notes in
                    for i in notes.indices where (notes[i]["id"] as! String).hasPrefix("02AF") {
                        notes[i]["rtfBase64"] = ""
                        notes[i]["text"] = "外部改写\n☐ 新事项\n☑ 已办"
                    }
                    notes.removeAll { ($0["id"] as! String).hasPrefix("07D2") }
                    notes.append(["id": "EXTERNAL-1", "rtfBase64": "", "text": "外部新建\n☐ 一",
                                  "x": 900, "y": 300, "width": 260, "height": 260, "opacity": 1,
                                  "background": ["r": 0.9, "g": 0.9, "b": 0.88, "a": 1]])
                }
            }),
            (1.8, {
                let changed = note("02AF")
                check("outside-text", changed?.plainText == "外部改写\n☐ 新事项\n☑ 已办", changed?.plainText ?? "-")
                if let tv = changed?.textView, let storage = tv.textStorage {
                    let done = (storage.string as NSString).range(of: "已办").location
                    let item = (storage.string as NSString).range(of: "新事项").location
                    check("outside-text-styled",
                          storage.attribute(.strikethroughStyle, at: done, effectiveRange: nil) as? Int == 1
                          && ((storage.attribute(.paragraphStyle, at: item, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0) > 0)
                }
                check("outside-removed", note("07D2") == nil)
                check("outside-added", note("EXTERNAL-1")?.plainText == "外部新建\n☐ 一")
                // A local edit not yet saved meets an outside edit of the same note.
                lone.textView.setSelectedRange(NSRange(location: 0, length: 0))
                lone.textView.insertText("本地", replacementRange: NSRange(location: 0, length: 0))
                editOutside { notes in
                    for i in notes.indices where (notes[i]["id"] as! String).hasPrefix("B86C") {
                        notes[i]["rtfBase64"] = ""
                        notes[i]["text"] = "外部同时改"
                    }
                }
            }),
            (1.8, {
                let backups = (try? FileManager.default.contentsOfDirectory(
                    atPath: AppEnvironment.current.dataDirectory.appendingPathComponent("backups").path)) ?? []
                check("conflict-local-wins", lone.plainText.hasPrefix("本地"), lone.plainText)
                check("conflict-backup", backups.contains { $0.contains("-conflict") }, "\(backups)")
                let saved = (try? Data(contentsOf: AppEnvironment.current.notesFileURL))
                    .flatMap { try? JSONDecoder().decode([NoteData].self, from: $0) } ?? []
                check("saved-text-copy", saved.first { $0.id.hasPrefix("B86C") }?.text?.hasPrefix("本地") == true)
                // ⌘↩ ticks the caret's item; 清除已勾选 removes it.
                let ext = note("EXTERNAL-1")!
                ext.window?.makeKeyAndOrderFront(nil)
                ext.textView.setSelectedRange(NSRange(location: (ext.plainText as NSString).length, length: 0))
                ext.toggleItemAction()
            }),
            (0.2, {
                let ext = note("EXTERNAL-1")!
                let ticked = ext.plainText == "外部新建\n☑ 一"
                ext.clearCheckedAction()
                check("tick-and-clear", ticked && ext.plainText == "外部新建", ext.plainText)
                // Lifting the top sheet's corner shows the sheet under it.
                app.stackFrontToBack(of: lone).first?.curlHint(true)
            }),
            (0.5, {
                let stack = app.stackFrontToBack(of: lone)
                let hidden = { (c: NoteWindowController) in c.textView.enclosingScrollView?.isHidden == true }
                check("peek-shows-sheet-below", stack.count > 2 && !hidden(stack[1]) && stack.dropFirst(2).allSatisfy(hidden))
                stack.first?.curlHint(false)
            }),
            (0.5, {
                let stack = app.stackFrontToBack(of: lone)
                check("peek-ends", stack.dropFirst().allSatisfy { $0.textView.enclosingScrollView?.isHidden == true })
                // Picking a colour stores that family's colour; the text stays.
                guard let top = stack.first else { out("DONE"); return }
                let text = top.noteData.rtfBase64
                top.setBackground(ColorFamily.green.storedColor.nsColor)
                let stored = top.noteData.background.nsColor
                check("colour-family", stored.isClose(to: ColorFamily.green.storedColor.nsColor, tolerance: 0.002)
                      && top.display.titleInk.isClose(to: ColorFamily.green.titleInk.nsColor, tolerance: 0.004)
                      && top.noteData.rtfBase64 == text)
                out("DONE")
            }),
        ])
    }
}

/// What the `showcase` renders stand the notes on: a photo wallpaper, a
/// dense light document (a sheet with coloured cells and links), or a dark
/// code editor.
final class BusyBackdrop: NSView {
    enum Kind: String, CaseIterable { case photo, document, editor }
    var kind: Kind = .photo { didSet { needsDisplay = true } }
    private static let photo = NSImage(contentsOfFile: "/System/Library/Desktop Pictures/Sonoma.heic")

    override func draw(_ dirtyRect: NSRect) {
        switch kind {
        case .photo:
            guard let image = Self.photo else { NSColor.systemTeal.setFill(); bounds.fill(); return }
            let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                  width: size.width, height: size.height))
        case .document: drawDocument()
        case .editor: drawEditor()
        }
    }

    private var seed: UInt64 = 1
    private func next(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(max(1, n)))
    }

    private func drawDocument() {
        seed = 7
        NSColor.white.setFill()
        bounds.fill()
        let words = ["季度", "收入", "留存", "Q4 report", "渠道", "转化率", "iOS", "Android", "合计", "预算",
                     "https://example.com/plan", "负责人", "进行中", "已完成", "风险", "12,480", "3.2%", "¥86,300"]
        let font = NSFont.systemFont(ofSize: 13)
        var y = bounds.maxY - 26
        var row = 0
        while y > 0 {
            if row % 2 == 1 { NSColor(white: 0.965, alpha: 1).setFill(); NSRect(x: 0, y: y - 6, width: bounds.width, height: 22).fill() }
            var x: CGFloat = 12
            while x < bounds.width {
                let cell: CGFloat = 120
                let pick = next(10)
                if pick == 0 { NSColor(srgbRed: 0.80, green: 0.93, blue: 0.82, alpha: 1).setFill(); NSRect(x: x - 6, y: y - 6, width: cell, height: 22).fill() }
                if pick == 1 { NSColor(srgbRed: 0.99, green: 0.84, blue: 0.82, alpha: 1).setFill(); NSRect(x: x - 6, y: y - 6, width: cell, height: 22).fill() }
                if pick == 2 { NSColor(srgbRed: 1.0, green: 0.93, blue: 0.70, alpha: 1).setFill(); NSRect(x: x - 6, y: y - 6, width: cell, height: 22).fill() }
                let word = words[next(words.count)]
                let color: NSColor = word.hasPrefix("http") ? .linkColor : (row == 0 ? .black : NSColor(white: 0.12, alpha: 1))
                NSAttributedString(string: word, attributes: [.font: row == 0 ? NSFont.boldSystemFont(ofSize: 13) : font,
                                                               .foregroundColor: color]).draw(at: NSPoint(x: x, y: y - 2))
                NSColor(white: 0.85, alpha: 1).setFill()
                NSRect(x: x + cell - 7, y: y - 6, width: 1, height: 22).fill()
                x += cell
            }
            y -= 22
            row += 1
        }
        // A chart block, as documents have.
        let chart = NSRect(x: bounds.width * 0.58, y: bounds.height * 0.18, width: 360, height: 220)
        NSColor.white.setFill(); chart.fill()
        for i in 0..<9 {
            let h = CGFloat(40 + next(160))
            [NSColor.systemBlue, .systemOrange, .systemGreen][i % 3].setFill()
            NSRect(x: chart.minX + 16 + CGFloat(i) * 37, y: chart.minY + 10, width: 24, height: h).fill()
        }
    }

    private func drawEditor() {
        seed = 11
        NSColor(srgbRed: 0.118, green: 0.122, blue: 0.137, alpha: 1).setFill()
        bounds.fill()
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let tokens: [(String, NSColor)] = [
            ("func", .systemPink), ("let", .systemPink), ("return", .systemPink), ("guard", .systemPink),
            ("total", .white), ("items", .white), ("note.frame", .white), ("self", .systemPurple),
            ("\"已完成\"", .systemOrange), ("\"Q4\"", .systemOrange), ("42", .systemYellow), ("0.72", .systemYellow),
            ("// 合计每一行", .systemGray), ("// TODO: 收起", .systemGray), ("reduce", .systemTeal), ("map", .systemTeal),
            ("{", .white), ("}", .white), ("=", .white), ("(", .white), (")", .white),
        ]
        var y = bounds.maxY - 20
        var line = 1
        while y > 0 {
            NSAttributedString(string: String(format: "%4d", line), attributes: [.font: font, .foregroundColor: NSColor.systemGray])
                .draw(at: NSPoint(x: 6, y: y))
            var x: CGFloat = 52 + CGFloat(next(4)) * 28
            let count = 3 + next(10)
            for _ in 0..<count {
                let (t, c) = tokens[next(tokens.count)]
                let a = NSAttributedString(string: t + " ", attributes: [.font: font, .foregroundColor: c])
                a.draw(at: NSPoint(x: x, y: y))
                x += a.size().width
                if x > bounds.width { break }
            }
            y -= 17
            line += 1
        }
    }
}
#endif
