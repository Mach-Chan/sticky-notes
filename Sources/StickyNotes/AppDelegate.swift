import AppKit
import ServiceManagement
import StickyNotesCore

/// Owns all note windows, loads/saves the store, and coordinates everything
/// that involves more than one note: stacks, snapping, docking groups,
/// archiving and reminders.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let environment = AppEnvironment.current
    private lazy var store = NoteStore(fileURL: environment.notesFileURL)
    private lazy var torn = TornNoteStore(fileURL: environment.dataDirectory.appendingPathComponent("torn.json"))
    private lazy var archiveStore = NoteArchive(folderURL: environment.archiveDirectory)
    private(set) lazy var pictures = PictureStore(dataDirectory: environment.dataDirectory)
    /// Pictures as shown (softened) with their veil and the veil their
    /// controls need, one copy per file
    /// however many notes use it.
    private var shownPictures: [String: ShownPicture] = [:]
    private var instanceLock: InstanceLock?

    /// Every note, ordered back → front. Saved in this order, so stacks and
    /// overlaps come back the same way up after a relaunch.
    private(set) var controllers: [NoteWindowController] = []
    private var saveTimer: Timer?
    private var externalTimer: Timer?
    /// Notes whose content was edited here since the last save: their
    /// version wins over an outside edit that arrives in between.
    private var contentDirty = Set<String>()
    /// Ids in notes.json as last read or written: tells a note added here
    /// from one removed elsewhere, and a note torn off here from one added
    /// elsewhere.
    private var knownOnDisk = Set<String>()
    private var snapTimer: Timer?
    private var reminderTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    /// Saving is switched off when the notes file could not be read and could
    /// not be copied aside either — it must never be overwritten then.
    private var savingDisabled = false
    private var saveErrorShown = false
    /// Set once the app starts quitting. From then on AppKit closes every
    /// window; nothing may be removed from the model any more.
    private(set) var isTerminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One running copy per data folder, or two copies would overwrite
        // each other's notes.
        guard let lock = InstanceLock(directory: environment.dataDirectory) else {
            activateOtherInstance()
            exit(0)
        }
        instanceLock = lock

        installTerminationSignalHandlers()
        guard let saved = loadNotes() else { exit(0) }
        knownOnDisk = Set(saved.map(\.id))
        // A stack left fanned out by an earlier version goes back together;
        // the marks it stored are not written again.
        restore(StackLayout.settlingFannedOut(saved))

        #if DEBUG
        if Scenario.name == nil { NSApp.activate(ignoringOtherApps: true) }
        #else
        NSApp.activate(ignoringOtherApps: true)
        #endif
        refreshStackBadges()
        scheduleNextReminder()
        observeSystemChanges()
        watchForOutsideEdits()
        if saved.contains(where: { $0.fanOut != nil }) { scheduleSave() }
        #if DEBUG
        Scenario.start()
        #endif
    }

    private func activateOtherInstance() {
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.processIdentifier != me }) {
            other.activate()
        } else {
            FileHandle.standardError.write(Data("便利贴已在使用 \(environment.dataDirectory.path)\n".utf8))
        }
    }

    // MARK: - Loading

    /// Reads the notes file. Anything that cannot be read is copied aside
    /// before the app goes on; nil means the user chose to quit.
    private func loadNotes() -> [NoteData]? {
        switch store.load() {
        case .noFile:
            return []
        case .loaded(let notes, let dropped, let copy):
            if dropped > 0 {
                let alert = NSAlert()
                alert.messageText = "有 \(dropped) 张便签无法读取"
                alert.informativeText = "其余 \(notes.count) 张已正常打开。"
                    + (copy.map { "\n\n原文件已原样保存为：\n\($0.path)" } ?? "")
                alert.addButton(withTitle: "好")
                if copy != nil { alert.addButton(withTitle: "在访达中显示") }
                if alert.runModal() == .alertSecondButtonReturn, let copy {
                    NSWorkspace.shared.activateFileViewerSelecting([copy])
                }
            }
            return notes
        case .unreadable(let copy, let reason):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "便签文件无法读取（\(reason)）"
            if let copy {
                alert.informativeText = "原文件已原样保存为：\n\(copy.path)\n\n继续将从一张空白便签开始。"
            } else {
                savingDisabled = true
                alert.informativeText = "原文件也无法另存一份，为了不覆盖它，本次运行不会保存任何改动。\n\n\(store.fileURL.path)"
            }
            alert.addButton(withTitle: "继续")
            alert.addButton(withTitle: "退出")
            if copy != nil { alert.addButton(withTitle: "在访达中显示") }
            switch alert.runModal() {
            case .alertSecondButtonReturn:
                return nil
            case .alertThirdButtonReturn:
                if let copy { NSWorkspace.shared.activateFileViewerSelecting([copy]) }
            default:
                break
            }
            return []
        }
    }

    /// Opens the saved notes, back to front. Notes that ended up off every
    /// screen are brought back (with their stack); docked stacks go straight
    /// to their strip at the screen edge.
    private func restore(_ saved: [NoteData]) {
        guard !saved.isEmpty else {
            createNote(from: newNoteData(at: StackLayout.cascadeOrigin(base: defaultOrigin(), occupied: [])))
            return
        }
        var docked: [NoteWindowController] = []
        for data in rescued(saved) {
            let controller = NoteWindowController(data: data, coordinator: self)
            controllers.append(controller)
            if data.docked == true {
                docked.append(controller)
            } else {
                controller.showWindow(nil)
                controller.window?.makeKeyAndOrderFront(nil)
            }
        }
        // Docked notes: the frontmost sheet of each stack shows the strip,
        // the sheets under it stay tucked away.
        var handled = Set<ObjectIdentifier>()
        for c in docked.reversed() where !handled.contains(ObjectIdentifier(c)) {
            let group = docked.filter { StackLayout.sameStack(origin(of: $0), origin(of: c)) }
            group.forEach { handled.insert(ObjectIdentifier($0)) }
            for member in group {
                member.restoreDocked(showStrip: member === c, sheetCount: group.count)
            }
        }
    }

    private func origin(of c: NoteWindowController) -> CGPoint {
        c.window?.frame.origin ?? .zero
    }

    /// Moves notes that are (nearly) off every screen back on, keeping each
    /// stack together.
    private func rescued(_ notes: [NoteData]) -> [NoteData] {
        let screens = NSScreen.screens.map(\.visibleFrame)
        var result = notes
        var moved = Set<Int>()
        for i in result.indices where !moved.contains(i) {
            let leader = result[i].frame
            let stack = result.indices.filter {
                !moved.contains($0) && StackLayout.sameStack(result[$0].frame.origin, leader.origin)
            }
            stack.forEach { moved.insert($0) }
            guard let target = StackLayout.rescuedFrame(leader, screens: screens) else { continue }
            let dx = target.minX - leader.minX, dy = target.minY - leader.minY
            for j in stack {
                result[j].x += Double(dx)
                result[j].y += Double(dy)
            }
        }
        return result
    }

    // MARK: - Edits from other tools
    //
    // Scripts and assistants may rewrite notes.json while the app runs. The
    // app looks for that every second and takes the new content in place;
    // nobody needs to quit it first. Content edited here and not yet saved
    // wins, and the outside version is kept as a backup.

    private func watchForOutsideEdits() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pullOutsideEdits()
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        externalTimer = timer
    }

    private func pullOutsideEdits() {
        guard !isTerminating, !savingDisabled,
              case .notes(let incoming) = store.checkForExternalChange() else { return }
        applyOutside(incoming)
    }

    private func applyOutside(_ incoming: [NoteData]) {
        var current = Dictionary(controllers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var keptLocal = false
        for data in incoming {
            if let c = current.removeValue(forKey: data.id) {
                if contentDirty.contains(c.id) { keptLocal = true } else { c.apply(data) }
                continue
            }
            // Torn off here since the last save: that stays.
            if knownOnDisk.contains(data.id) { keptLocal = true; continue }
            let c = NoteWindowController(data: data, coordinator: self)
            controllers.append(c)
            if data.docked == true {
                let joinsDockedStack = stackMembers(of: c).contains { $0 !== c && $0.isDocked }
                c.restoreDocked(showStrip: !joinsDockedStack, sheetCount: stackMembers(of: c).count)
            } else {
                c.showWindow(nil)
                c.window?.orderFront(nil)
            }
        }
        for c in current.values {
            // New here and not saved yet, or edited here: keep it.
            guard knownOnDisk.contains(c.id), !contentDirty.contains(c.id) else {
                keptLocal = keptLocal || contentDirty.contains(c.id)
                continue
            }
            // Removed by the other tool: still one ⇧⌘T away.
            leaveSpread(c)
            if !c.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { torn.push(c.noteData) }
            controllers.removeAll { $0 === c }
            c.window?.close()
        }
        if keptLocal { store.backupCurrentFile(reason: "conflict") }
        knownOnDisk = Set(incoming.map(\.id))
        forgetOwnSizesOutsideStacks()
        refreshStackBadges()
        scheduleSave()
    }

    // MARK: - System changes

    private func observeSystemChanges() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(clockChanged),
                           name: .NSSystemClockDidChange, object: nil)
        center.addObserver(self, selector: #selector(clockChanged),
                           name: .NSSystemTimeZoneDidChange, object: nil)
    }

    /// A display went away (or was rearranged): bring stranded notes back.
    @objc private func screensChanged() {
        guard !isTerminating else { return }
        endSpread(animated: false)
        let screens = NSScreen.screens.map(\.visibleFrame)
        var seen = Set<ObjectIdentifier>()
        for c in controllers where !seen.contains(ObjectIdentifier(c)) {
            let group = stackMembers(of: c)
            group.forEach { seen.insert(ObjectIdentifier($0)) }
            guard let frame = c.window?.frame,
                  let target = StackLayout.rescuedFrame(frame, screens: screens) else { continue }
            for member in group {
                guard let w = member.window else { continue }
                let f = w.frame.offsetBy(dx: target.minX - frame.minX, dy: target.minY - frame.minY)
                if member.isDocked {
                    member.relocateDocked(to: f)
                } else {
                    w.setFrame(f, display: true)
                }
            }
        }
        refreshStackBadges()
        scheduleSave()
    }

    @objc private func clockChanged() {
        scheduleNextReminder()
    }

    // MARK: - Daily reminders (12:00 / 18:00): pop docked notes back out

    private let reminderHours = [12, 18]

    private func scheduleNextReminder() {
        reminderTimer?.invalidate()
        guard environment.remindersEnabled else { return }
        let calendar = Calendar.current
        let now = Date()
        let next = reminderHours.compactMap {
            calendar.nextDate(after: now,
                              matching: DateComponents(hour: $0, minute: 0),
                              matchingPolicy: .nextTime)
        }.min()
        guard let next else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            self?.fireReminder()
        }
        RunLoop.main.add(timer, forMode: .common)
        reminderTimer = timer
    }

    private func fireReminder() {
        controllers.forEach { $0.remindExpand() }
        // The evening run doubles as an end-of-day ritual: compile the day's
        // digest and show it (silently skipped when nothing was archived).
        // `>= 17` also covers a sleep-delayed 18:00 timer firing later.
        if Calendar.current.component(.hour, from: Date()) >= 17,
           let url = archiveStore.regenerateDailySummary() {
            NSWorkspace.shared.open(url)
        }
        scheduleNextReminder()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon: bring the notes back into view, or start a
    /// fresh one when there are none.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if controllers.isEmpty {
            newNote(nil)
        } else if !controllers.contains(where: { $0.window?.isVisible == true }) {
            let leaders = controllers.filter(\.isStripVisible)
            for (i, c) in leaders.reversed().enumerated() {
                c.expandFromDock(makeKey: i == 0, collapseAfter: 4)
            }
        }
        return false
    }

    // MARK: - Quitting
    //
    // AppKit's `terminate:` closes every window after `applicationWillTerminate`
    // (`-[NSWindow _closeForTermination]`). Closing a window therefore must
    // never mean "delete the note": notes leave the model only through
    // `deleteNote(_:)`, which is reached solely by tearing a note off.

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isTerminating = true
        saveNow()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        saveNow()
    }

    /// `kill <pid>` / Ctrl-C quit through the normal path so the latest
    /// edits are flushed instead of lost with the debounce timer.
    private func installTerminationSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Note lifecycle

    private func newNoteData(at origin: CGPoint) -> NoteData {
        NoteData.makeDefault(id: UUID().uuidString, at: origin, background: NoteDefaults.backgroundRGBA)
    }

    @objc func newNote(_ sender: Any?) {
        let occupied = controllers.compactMap { $0.window?.frame.origin }
        let origin = StackLayout.cascadeOrigin(base: defaultOrigin(), occupied: occupied)
        createNote(from: newNoteData(at: origin), animateIn: true)
        refreshStackBadges()
        saveNow()
    }

    @discardableResult
    private func createNote(from data: NoteData, animateIn: Bool = false) -> NoteWindowController {
        let controller = NoteWindowController(data: data, coordinator: self)
        controllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        if animateIn { controller.animateIn() }
        return controller
    }

    /// The only way a note leaves the model (it was torn off). Its content is
    /// kept in the torn-notes list so the tear can be undone.
    func deleteNote(_ controller: NoteWindowController) {
        guard !isTerminating, controllers.contains(controller) else { return }
        leaveSpread(controller)
        let data = controller.noteData
        let wasKey = controller.window?.isKeyWindow == true
        let below = stackMembers(of: controller).filter { $0 !== controller }
        if !controller.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(data.decorations ?? []).isEmpty || data.backgroundImage != nil {
            torn.push(data)
        }
        controllers.removeAll { $0 === controller }
        forgetOwnSizesOutsideStacks()
        saveNow()
        removeUnusedPictures()
        // Keep working down the pad: the sheet underneath takes focus.
        if wasKey, let next = zOrdered(below).last(where: { $0.window?.isVisible == true }) {
            next.window?.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.async { [weak self] in self?.refreshStackBadges() }
    }

    /// 「恢复撕下的便签」: puts the most recently torn note back where it was.
    @objc func restoreTornNote(_ sender: Any?) {
        guard var data = torn.popLatest() else { return }
        if controllers.contains(where: { $0.id == data.id }) { data.id = UUID().uuidString }
        let wasDocked = data.docked == true
        data.docked = false
        data = rescued([data])[0]
        let controller = createNote(from: data, animateIn: true)
        if wasDocked, let edge = controller.touchedDockEdge {
            controller.dock(to: edge)
            dockPartners(of: controller)
        }
        refreshStackBadges()
        saveNow()
    }

    // MARK: - Background pictures

    typealias ShownPicture = (image: NSImage, veil: CGFloat, controlVeil: CGFloat)

    func picture(named name: String) -> ShownPicture? {
        if let shown = shownPictures[name] { return shown }
        guard let stored = pictures.image(named: name) else { return nil }
        let soft = PictureStore.preparedForDisplay(stored)
        let pixels = PictureReadability.pixels(of: soft)
        let shown = (image: NSImage(cgImage: soft, size: NSSize(width: soft.width, height: soft.height)),
                     veil: CGFloat(PictureReadability.veil(for: pixels)),
                     controlVeil: CGFloat(PictureReadability.controlVeil(for: pixels)))
        shownPictures[name] = shown
        return shown
    }

    /// Deletes the stored pictures no note uses any more: neither one on
    /// screen nor a torn-off one that ⇧⌘T can still bring back.
    func removeUnusedPictures() {
        var used = Set(controllers.compactMap(\.pictureName))
        for entry in torn.entries { if let name = entry.note.backgroundImage { used.insert(name) } }
        pictures.removeUnused(keeping: used)
        shownPictures = shownPictures.filter { used.contains($0.key) }
    }

    // MARK: - Archive

    /// Writes a PNG + TXT of a note into today's archive folder.
    @discardableResult
    func archive(png: Data?, text: String, from controller: NoteWindowController) -> Bool {
        do {
            return try archiveStore.save(png: png, text: text) != nil
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "归档失败"
            alert.informativeText = "\(error.localizedDescription)\n\n\(archiveStore.folderURL.path)"
            alert.runModal()
            return false
        }
    }

    @objc func openDailySummary(_ sender: Any?) {
        if let url = archiveStore.regenerateDailySummary() {
            NSWorkspace.shared.open(url)
        } else {
            let alert = NSAlert()
            alert.messageText = "今天还没有归档的便签"
            alert.informativeText = "撕下有内容的便签（拖左下角卷页）或按 ⌘S 手动归档后，即可生成日报。"
            alert.runModal()
        }
    }

    @objc func openArchiveFolder(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: archiveStore.folderURL,
                                                 withIntermediateDirectories: true)
        NSWorkspace.shared.open(archiveStore.folderURL)
    }

    // MARK: - Positioning

    private func defaultOrigin() -> CGPoint {
        guard let screen = NSScreen.main else { return CGPoint(x: 200, y: 200) }
        let f = screen.visibleFrame
        return CGPoint(x: f.midX - NoteData.defaultSize.width / 2, y: f.midY - NoteData.defaultSize.height / 2)
    }

    // MARK: - Z-order

    /// Brings `controllers` in line with the on-screen stacking (back →
    /// front). Hidden notes (docked sheets) keep their place.
    private func syncZOrder() {
        let numbers = NSWindow.windowNumbers(options: []) ?? []
        var rank: [Int: Int] = [:]
        for (i, n) in numbers.enumerated() { rank[n.intValue] = i }   // 0 = front
        let slots = controllers.indices.filter { i in
            guard let w = controllers[i].window, w.isVisible else { return false }
            return rank[w.windowNumber] != nil
        }
        let sorted = slots.map { controllers[$0] }.sorted {
            rank[$0.window!.windowNumber]! > rank[$1.window!.windowNumber]!
        }
        for (slot, c) in zip(slots, sorted) { controllers[slot] = c }
    }

    /// This note's stack, top sheet first.
    func stackFrontToBack(of controller: NoteWindowController) -> [NoteWindowController] {
        zOrdered(stackMembers(of: controller)).reversed()
    }

    /// Puts a sheet on top of its stack.
    func bringToTop(_ controller: NoteWindowController) {
        controller.window?.makeKeyAndOrderFront(nil)
        refreshStackBadges()
        scheduleSave()
    }

    /// `group` ordered back → front.
    private func zOrdered(_ group: [NoteWindowController]) -> [NoteWindowController] {
        syncZOrder()
        return controllers.filter { c in group.contains { $0 === c } }
    }

    // MARK: - Stacking, snapping & docking

    /// Called continuously while a single sheet is dragged by its body. Once
    /// the mouse button is released, settle it.
    func noteMoved(_ controller: NoteWindowController) {
        snapTimer?.invalidate()
        snapTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self, weak controller] _ in
            guard let self, let controller else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 {
                self.noteMoved(controller)   // still dragging — check again later
                return
            }
            self.finishDrag(of: controller, wholeStack: false)
        }
    }

    /// A drag ended: pile onto a stack, snap flush to a neighbour, and dock
    /// when touching a screen edge. A header drag moves the whole stack, and
    /// the stack settles as one. Sheets piled onto a stack take its size; a
    /// sheet dragged out of a stack takes back the size it had before.
    func finishDrag(of controller: NoteWindowController, wholeStack: Bool) {
        guard let window = controller.window, !isTerminating else { return }
        let group = wholeStack ? stackMembers(of: controller) : [controller]
        // Dragged out of a spread row: it stays where it was dropped.
        group.forEach(leaveSpread)
        let others = controllers.filter { c in
            !group.contains { $0 === c } && c.window?.isVisible == true
        }
        let candidates = others.map { $0.window!.frame }
        var frame = window.frame
        var snap = StackLayout.snap(moving: frame, candidates: candidates)
        var leaving = false
        if case .stack = snap {} else if group.count == 1, let own = ownSizes.size(of: controller.id) {
            // Out of its stack: its own size again, top-left corner kept.
            frame = StackLayout.resized(frame, to: own)
            snap = StackLayout.snap(moving: frame, candidates: candidates)
            if case .stack = snap {} else { leaving = true }
        }
        var target = frame
        var pileOnto: NoteWindowController?
        switch snap {
        case .none:
            break
        case .stack(let index, let origin):
            target = NSRect(origin: origin, size: candidates[index].size)
            pileOnto = others[index]
        case .edge(let origin):
            target.origin = origin
        }
        if leaving { _ = ownSizes.leave(controller.id) }
        if pileOnto != nil {
            for c in group { ownSizes.piled(c.id, size: c.window?.frame.size ?? target.size, onto: target.size) }
        }
        let area = DockArea(for: target)
        var dockEdge = area?.edge(for: target)
        // Onto a docked stack: in its frame and docked with it. A sheet left
        // undocked on a docked stack stays out while the stack rolls up under
        // it, and the stack no longer rolls out right.
        if let pileOnto, pileOnto.isDocked, let stackFrame = pileOnto.window?.frame {
            target = stackFrame
            dockEdge = pileOnto.dockEdge
        }
        if let dockEdge, let area {
            target = StackLayout.dockedFrame(target, edge: dockEdge, in: area.visible)
        }

        // Sheets dropped on a stack go on top of it, keeping their own order.
        if let pileOnto {
            let base = zOrdered(stackMembers(of: pileOnto)).last?.window ?? pileOnto.window!
            var above = base
            for c in zOrdered(group) {
                guard let w = c.window else { continue }
                w.order(.above, relativeTo: above.windowNumber)
                above = w
            }
        }

        // Where each sheet ends up: moved along with the one dragged, at the
        // stack's size when piled.
        let dx = target.minX - frame.minX, dy = target.minY - frame.minY
        let destinations = group.map { c -> NSRect in
            guard let w = c.window else { return .zero }
            if c === controller { return target }
            let moved = w.frame.offsetBy(dx: dx, dy: dy)
            return pileOnto == nil ? moved : NSRect(origin: moved.origin, size: target.size)
        }
        let settle = { [weak self] in
            guard let self else { return }
            if let dockEdge {
                controller.dock(to: dockEdge)
                self.dockPartners(of: controller)
            } else {
                group.forEach { $0.undock() }
            }
            self.forgetOwnSizesOutsideStacks()
            self.refreshStackBadges()
            self.scheduleSave()
        }
        // A sheet taking another size takes it at once, where it was let go
        // (top-left kept); only the move is animated. Resized on every frame
        // of the glide, the sheet was laid out and redrawn whole each frame,
        // and drops onto or out of a stack stuttered.
        for c in group { c.isAnimatingDock = true }
        for (c, f) in zip(group, destinations) {
            guard let w = c.window, w.frame.size != f.size else { continue }
            w.setFrame(StackLayout.resized(w.frame, to: f.size), display: true)
        }
        guard zip(group, destinations).contains(where: { $0.window?.frame != $1 }) else {
            for c in group { c.isAnimatingDock = false }
            settle()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (c, f) in zip(group, destinations) {
                c.window?.animator().setFrame(f, display: true)
            }
        }, completionHandler: {
            for c in group { c.isAnimatingDock = false }
            settle()
        })
    }

    /// The sizes sheets had before they were piled onto a stack.
    private var ownSizes = OwnSizes()

    /// A sheet left alone (the others of its stack went away) keeps the size
    /// it shows: only a sheet dragged out takes back its own.
    private func forgetOwnSizesOutsideStacks() {
        let stacked = controllers.filter { c in isSpread(c) || stackMembers(of: c).count > 1 }
        ownSizes.keep(only: Set(stacked.map(\.id)))
    }

    /// Notes whose origins coincide (within 3 pt) form a stack.
    func stackMembers(of controller: NoteWindowController) -> [NoteWindowController] {
        guard let o = controller.window?.frame.origin else { return [controller] }
        return controllers.filter { c in
            guard let co = c.window?.frame.origin else { return false }
            return StackLayout.sameStack(co, o)
        }
    }

    /// Dock every note stacked with the leader (they share its strip).
    func dockPartners(of leader: NoteWindowController) {
        for c in stackMembers(of: leader) where c !== leader {
            c.dockAsPartner(to: leader.dockEdge)
        }
    }

    /// Does any other sheet in this stack already own a visible strip?
    func hasStripLeader(besides controller: NoteWindowController) -> Bool {
        stackMembers(of: controller).contains { $0 !== controller && $0.isStripVisible }
    }

    /// The sheet that should roll up and own the strip for a docked stack:
    /// the frontmost visible one.
    func dockLeader(of controller: NoteWindowController) -> NoteWindowController {
        let docked = stackMembers(of: controller).filter(\.isDocked)
        if let strip = docked.first(where: \.isStripVisible) { return strip }
        return zOrdered(docked).last(where: { $0.window?.isVisible == true }) ?? controller
    }

    func collapsePartners(of leader: NoteWindowController) {
        for c in stackMembers(of: leader) where c !== leader && c.isDocked {
            c.collapseAsPartner()
        }
    }

    /// Bring the tucked sheets back out under the leader, in their order.
    func expandPartners(of leader: NoteWindowController) {
        guard var upper = leader.window else { return }
        let hidden = stackMembers(of: leader).filter {
            $0 !== leader && $0.isDocked && $0.window?.isVisible == false
        }
        for c in zOrdered(hidden).reversed() {
            c.expandAsPartner(below: upper)
            if let w = c.window { upper = w }
        }
    }

    func redrawAllSheets() {
        controllers.forEach { $0.redrawChrome() }
    }

    func refreshStackBadges() {
        var seen = Set<ObjectIdentifier>()
        for c in controllers where !seen.contains(ObjectIdentifier(c)) {
            let group = zOrdered(stackMembers(of: c))   // back → front
            for (below, member) in group.enumerated() {
                seen.insert(ObjectIdentifier(member))
                member.updateStackCount(group.count, below: below)
                // A docked stack that lost its strip owner tucks away again.
                if member.isDocked, dockLeader(of: member) === member { member.ensureCollapseScheduled() }
            }
        }
    }

    // MARK: - Display

    /// Shows notes in the system font, or in the fonts they are stored in.
    @objc func toggleSystemFont(_ sender: NSMenuItem) {
        reopenAllNotes { Look.showsSystemFont.toggle() }
    }

    /// Saves every note as stored, applies `change`, then reopens every note
    /// in the same order, stacks and docking. Nothing stored changes.
    private func reopenAllNotes(_ change: () -> Void) {
        guard !isTerminating, !savingDisabled else { return }
        endSpread(animated: false)
        saveNow()
        syncZOrder()
        let notes = controllers.map(\.noteData)
        change()
        guard !notes.isEmpty else { return }
        let old = controllers
        controllers = []
        for c in old {
            c.window?.orderOut(nil)
            c.window?.close()          // closing never deletes a note
        }
        restore(notes)
        refreshStackBadges()
    }

    // MARK: - Spreading a stack out for a look
    //
    // 散开这一叠 lays the sheets of a stack side by side for a moment (along
    // the edge it is docked to) over a lightly dimmed screen. Clicking the
    // dimmed part, Esc, ⌥⌘S again or 收回 on any sheet puts them back as they
    // were, the sheet last clicked on top, and a docked stack rolls straight
    // back into its strip. The spread lives in memory only: notes.json
    // always holds where the sheets rest in their stack.

    /// A stack spread out right now.
    private final class Spread {
        /// The sheets still in the row, back → front as they lie in the stack.
        var members: [NoteWindowController]
        /// Where each sheet rests in its stack.
        let resting: [ObjectIdentifier: NSRect]
        /// The edge the stack is docked to, nil when docked nowhere.
        let edge: DockEdge?
        /// The sheet clicked last: it goes on top when the stack is put back.
        var picked: NoteWindowController?
        let dimmer: NSWindow
        var keyMonitor: Any?
        var observer: NSObjectProtocol?

        init(members: [NoteWindowController], edge: DockEdge?, dimmer: NSWindow) {
            self.members = members
            self.resting = Dictionary(uniqueKeysWithValues: members.map { (ObjectIdentifier($0), $0.window?.frame ?? .zero) })
            self.edge = edge
            self.dimmer = dimmer
        }

        func contains(_ c: NoteWindowController) -> Bool { members.contains { $0 === c } }
    }

    private var spread: Spread?

    /// How dark the screen behind a spread stack gets: lightly, or the
    /// frosted sheets would turn grey with it.
    static let spreadDim: CGFloat = 0.15

    var isSpreading: Bool { spread != nil }

    func isSpread(_ c: NoteWindowController) -> Bool { spread?.contains(c) == true }

    /// Where a sheet of the spread stack rests in its stack (what is saved).
    func restingFrame(of c: NoteWindowController) -> NSRect? {
        guard let spread, spread.contains(c) else { return nil }
        return spread.resting[ObjectIdentifier(c)]
    }

    func canFanOut(_ controller: NoteWindowController) -> Bool {
        isSpread(controller) || stackMembers(of: controller).count > 1
    }

    /// 散开 / 收回这一叠 (⌥⌘S): puts back the stack that is spread out,
    /// whichever note is key; otherwise spreads the key note's stack.
    @objc func toggleSpread(_ sender: Any?) {
        if spread != nil { endSpread(); return }
        if let c = NSApp.keyWindow?.windowController as? NoteWindowController { spreadStack(from: c) }
    }

    /// Lays the sheets of `controller`'s stack side by side for a look.
    func spreadStack(from controller: NoteWindowController) {
        if spread != nil { endSpread(); return }
        guard !isTerminating else { return }
        let group = zOrdered(stackMembers(of: controller))   // back → front
        guard group.count > 1, let anchor = group.last?.window else { return }
        let docked = group.first(where: \.isDocked)
        let edge = docked?.dockEdge
        guard let screen = DockArea.screen(for: anchor.frame) else { return }
        let dimmer = makeDimmer(on: screen)
        let state = Spread(members: group, edge: edge, dimmer: dimmer)
        spread = state
        let targets = StackLayout.spreadFrames(group.map { $0.window?.frame ?? .zero }, edge: edge,
                                               in: screen.visibleFrame)

        // A docked stack comes out of its strip as it is; nothing rolls up
        // while it is spread.
        dimmer.alphaValue = 0
        dimmer.orderFront(nil)
        for c in group {
            c.isSpread = true
            c.collapseTimer?.invalidate()
            c.shutterWindow?.orderOut(nil)
            c.isAnimatingDock = true
            c.window?.orderFront(nil)
        }
        refreshStackBadges()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dimmer.animator().alphaValue = 1
            for (c, target) in zip(group, targets) { c.window?.animator().setFrame(target, display: true) }
        }, completionHandler: { [weak self] in
            group.forEach { $0.isAnimatingDock = false }
            self?.refreshStackBadges()
        })
        watchForSpreadEnd(state)
    }

    /// Ends the spread: Esc, another app coming forward, or a display change.
    private func watchForSpreadEnd(_ state: Spread) {
        let esc = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, self?.spread === state else { return event }
            self?.endSpread()
            return nil
        }
        let center = NotificationCenter.default
        let resign = center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            guard self?.spread === state else { return }
            self?.endSpread()
        }
        state.keyMonitor = esc
        state.observer = resign
    }

    /// The light veil over the screen behind a spread stack; a click on it
    /// puts the stack back.
    private func makeDimmer(on screen: NSScreen) -> NSWindow {
        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.animationBehavior = .none
        let view = DimView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.dim = Self.spreadDim
        view.onClick = { [weak self] in self?.endSpread() }
        view.autoresizingMask = [.width, .height]
        w.contentView = view
        w.setFrame(screen.frame, display: false)
        return w
    }

    /// A sheet dragged out of the row, torn off or docked leaves it; with
    /// fewer than two left the stack is put back.
    private func leaveSpread(_ c: NoteWindowController) {
        guard let spread, spread.contains(c) else { return }
        spread.members.removeAll { $0 === c }
        if spread.picked === c { spread.picked = nil }
        c.isSpread = false
        if spread.members.count < 2 { endSpread() }
    }

    /// A sheet of the spread row was clicked (or became key): it goes on
    /// top when the stack is put back.
    func notePicked(_ c: NoteWindowController) {
        if let spread, spread.contains(c) { spread.picked = c }
    }

    /// Puts the spread stack back: every sheet to where it rests, in the old
    /// order but the sheet clicked last on top, and a docked stack straight
    /// into its strip. `animated` false does it at once (before the notes
    /// are reopened or moved for a display change).
    func endSpread(animated: Bool = true) {
        guard let state = spread else { return }
        spread = nil
        if let monitor = state.keyMonitor { NSEvent.removeMonitor(monitor) }
        if let observer = state.observer { NotificationCenter.default.removeObserver(observer) }
        var order = state.members
        if let picked = state.picked, let i = order.firstIndex(where: { $0 === picked }) {
            order.append(order.remove(at: i))
        }
        for c in order {
            c.isSpread = false
            c.isAnimatingDock = true
        }
        let dimmer = state.dimmer
        let settle = { [weak self] in
            dimmer.orderOut(nil)
            dimmer.close()
            for c in order {
                c.isAnimatingDock = false
                c.window?.orderFront(nil)
            }
            guard let self, !self.isTerminating else { return }
            self.forgetOwnSizesOutsideStacks()
            if let edge = state.edge, let top = order.last {
                // Docked again as one stack, and rolled straight back up.
                top.dock(to: edge)
                self.dockPartners(of: top)
                self.refreshStackBadges()
                top.collapseToTab()
            } else {
                if NSApp.isActive { order.last?.window?.makeKeyAndOrderFront(nil) }
                self.refreshStackBadges()
            }
            self.scheduleSave()
        }
        let frames = order.map { state.resting[ObjectIdentifier($0)] ?? $0.window?.frame ?? .zero }
        guard animated else {
            for (c, f) in zip(order, frames) { c.window?.setFrame(f, display: true) }
            settle()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dimmer.animator().alphaValue = 0
            for (c, f) in zip(order, frames) { c.window?.animator().setFrame(f, display: true) }
        }, completionHandler: settle)
    }

    /// Stick a fresh sheet on top of an existing note (same size & position).
    func newNote(stackedOn controller: NoteWindowController) {
        guard !isSpread(controller) else { return }
        guard let f = controller.window?.frame else { return newNote(nil) }
        var data = newNoteData(at: f.origin)
        data.width = Double(f.width)
        data.height = Double(f.height)
        let fresh = createNote(from: data, animateIn: true)
        if controller.isDocked {
            fresh.dock(to: controller.dockEdge)
            dockPartners(of: fresh)
        }
        refreshStackBadges()
        saveNow()
    }

    // MARK: - Launch at login

    @objc func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        guard environment.launchAtLoginAvailable else { return }
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法更改开机自启设置"
            alert.informativeText = "\(error.localizedDescription)\n\n提示：请使用 build.sh 打包出的「便利贴.app」运行时再开启此选项。"
            alert.runModal()
        }
    }

    // MARK: - Saving (debounced)

    func scheduleSave() {
        guard !isTerminating else { return }
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.saveNow()
        }
    }

    func noteContentChanged(_ controller: NoteWindowController) {
        contentDirty.insert(controller.id)
        scheduleSave()
    }

    func saveNow() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard !savingDisabled else { return }
        // Merge an outside edit first rather than writing over it. While
        // quitting, the store keeps a backup of it instead.
        if !isTerminating { pullOutsideEdits() }
        syncZOrder()
        let notes = controllers.map { $0.noteData }
        do {
            try store.save(notes)
            contentDirty.removeAll()
            knownOnDisk = Set(notes.map(\.id))
            for (c, data) in zip(controllers, notes) { c.diskRTF = data.rtfBase64 }
        } catch {
            NSLog("StickyNotes: save failed: %@", String(describing: error))
            guard !saveErrorShown, !isTerminating else { return }
            saveErrorShown = true
            let path = store.fileURL.path
            let message = error.localizedDescription
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "便签保存失败"
                alert.informativeText = "\(message)\n\n\(path)\n\n便利贴会继续尝试保存；在问题解决前请不要退出。"
                alert.runModal()
            }
        }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleLaunchAtLogin(_:)):
            guard environment.launchAtLoginAvailable else { return false }
            menuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
            return true
        case #selector(restoreTornNote(_:)):
            return !torn.isEmpty
        case #selector(toggleSpread(_:)):
            menuItem.title = spread == nil ? "散开这一叠" : "收回这一叠"
            guard spread == nil else { return true }
            return (NSApp.keyWindow?.windowController as? NoteWindowController).map { canFanOut($0) } ?? false
        case #selector(toggleSystemFont(_:)):
            menuItem.state = Look.showsSystemFont ? .on : .off
            return true
        default:
            return true
        }
    }
}
