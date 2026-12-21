import AppKit
import StickyNotesCore

/// Controls a single floating sticky-note window.
///
/// The window itself is borderless and transparent; the visible sheet is
/// `sheetView`. Its bottom-left corner lifts like a reading app's page turn
/// to peek at the sheet stacked behind, or tears the note off when dragged
/// past halfway (it gets archived first). Layout:
///
///   ╭────────────────────────────╮
///   │ ×      ⧉ 6        +│  ← drag area (whole stack), stack switcher, tear off / new sheet
///   │ 标题                 6 │  ← title in the note's colour, open items
///   │ ○ 待办，换行后与       │
///   │   方框后的文字对齐     │
///   │ ◟  B I U ☑ A− A+ ● 🎨 ˅  │  ← page curl + collapsible format bar
///   ╰────────────────────────────╯
///
/// The sheet is frosted glass (`Look`); the controls show only while the
/// pointer is over the note.
///
/// Behaviour is split across files: `+Curl` (page curl, tear-off, archive),
/// `+Dock` (screen-edge docking), `+Text` (formatting, checklist) and
/// `+Palette` (colors and defaults).
final class NoteWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate, NSTextStorageDelegate {

    let id: String
    weak var coordinator: AppDelegate?

    var backgroundColor: NSColor
    var opacity: Double
    var barCollapsed: Bool
    /// Stickers from earlier versions: no longer shown, kept as they were.
    var decorations: [DecorationData]
    /// One sheet of a stack spread out for a look (`AppDelegate.spreadStack`):
    /// its badge reads 收回, and it neither rolls up nor resizes meanwhile.
    var isSpread = false {
        didSet {
            guard isSpread != oldValue else { return }
            updateContentVisibility()
        }
    }
    /// The background picture's stored name (`PictureStore`), nil = glass.
    /// Kept as read even while its file cannot be shown.
    var pictureName: String?
    /// The veil over the picture as set by hand; nil = automatic.
    var pictureVeil: Double?
    /// The RTF this note last had on disk, to tell outside edits apart.
    var diskRTF: String

    // Views
    var sheetView: SheetView!
    var headerView: HeaderDragView!
    var stackBadge: NSButton!
    var formatBar: NSStackView!
    var expandButton: HoverButton!
    var resizeGrip: ResizeGripView!
    var inkButton: InkButton!
    private(set) var textView: ChecklistTextView!
    var cornerGrab: CornerGrabView!
    var scrollBottomWithBar: NSLayoutConstraint!
    var scrollBottomNoBar: NSLayoutConstraint!
    /// Bottom-edge constraints that move up when sheets peek out below.
    private var liftable: [(NSLayoutConstraint, CGFloat)] = []
    var palettePopover: NSPopover?
    var paletteController: PaletteViewController?
    var toastView: NSTextField?

    // Page curl
    var curl: CurlRenderer!
    var flapWindow: NSWindow!
    var curlProgress: CGFloat = 0
    var isTearingOff = false

    // Docking at a screen edge
    var isDocked = false
    var dockEdge: DockEdge = .top
    var shutterWindow: NSWindow?
    var shutterView: ShutterView?
    var collapseTimer: Timer?
    var shakeTimer: Timer?
    var lastEditAt: CFTimeInterval = 0
    var isAnimatingDock = false

    /// The header strip is moving the whole stack right now.
    var isStackDragging = false

    /// The note's colour as a clear accent (dots, ticked boxes).
    var accent: NSColor
    /// Maps stored fonts and inks to what is shown, and back.
    var display: DisplayStyle
    var closeButton: HoverButton!
    var plusButton: HoverButton!
    var glassMaterial: NSVisualEffectView!
    var glassTint: GlassTintView!
    var chromeShown = false
    /// Lies under another sheet of its stack. Such a sheet shows only its
    /// frosted paper (its edge peeks out below the top sheet), so the sheet
    /// on top, which blurs what is behind it, stays clean.
    var isCovered = false {
        didSet {
            guard isCovered != oldValue else { return }
            if isCovered { isPeekedAt = false }
            updateContentVisibility()
        }
    }
    /// The sheet above has its corner lifted: show the text to peek at.
    var isPeekedAt = false {
        didSet { if isPeekedAt != oldValue { updateContentVisibility() } }
    }

    let defaultFont = NoteDefaults.font
    var headerHeight: CGFloat { Look.headerHeight }
    static let minimumSize = NSSize(width: 190, height: 130)

    init(data: NoteData, coordinator: AppDelegate) {
        self.id = data.id
        self.coordinator = coordinator
        self.backgroundColor = data.background.nsColor
        self.opacity = data.opacity
        self.barCollapsed = data.barCollapsed ?? true
        self.decorations = data.decorations ?? []
        self.pictureName = data.backgroundImage
        self.pictureVeil = data.backgroundImageVeil
        self.diskRTF = data.rtfBase64
        self.dockEdge = data.dockedEdge ?? .top
        self.accent = Palette.accent(for: data.background.nsColor)
        self.display = DisplayStyle(titleInk: Palette.titleInk(for: data.background.nsColor),
                                    defaultFont: NoteDefaults.font)

        let frame = NSRect(x: data.x, y: data.y, width: data.width, height: data.height)
        let window = NotePanel(
            contentRect: frame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        configureWindow(window, frame: frame)
        buildContentView()
        setupFlapWindow()
        loadContent(data)
        applyBackground()
        applyPicture()
        setBarCollapsed(barCollapsed, persist: false)
        window.alphaValue = CGFloat(opacity)
        updateInkButton()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(textView)
    }

    // MARK: - Window / view setup

    /// Notes are paper: they keep the light appearance even in Dark Mode, so
    /// the caret, selection and controls stay legible on the light sheet.
    static let paperAppearance = NSAppearance(named: .aqua)

    private func configureWindow(_ window: NSWindow, frame: NSRect) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.minSize = Self.minimumSize
        window.appearance = Self.paperAppearance
        window.delegate = self
        window.setFrame(frame, display: false)
    }

    private func buildContentView() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true

        // The visible sheet: frosted material and its wash (subviews).
        sheetView = SheetView(frame: content.bounds)
        sheetView.autoresizingMask = [.width, .height]
        sheetView.wantsLayer = true
        content.addSubview(sheetView)

        // --- Header strip (drag area + tear off / new sheet) ---
        headerView = HeaderDragView()
        headerView.controller = self
        headerView.wantsLayer = true
        headerView.translatesAutoresizingMaskIntoConstraints = false

        closeButton = iconButton("xmark", action: #selector(closeNoteAction(_:)),
                                 tip: "撕下便利贴 (⌘W)", pointSize: 9)
        plusButton = iconButton("plus", action: #selector(newNoteOnStackAction),
                                tip: "在这叠上新贴一张 (⌘N 新建单独一张)", pointSize: 10)
        closeButton.alphaValue = 0
        plusButton.alphaValue = 0

        stackBadge = NSButton(title: "", target: self, action: #selector(showStackMenu(_:)))
        stackBadge.isBordered = false
        stackBadge.imagePosition = .imageLeading
        stackBadge.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "一叠")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        stackBadge.contentTintColor = controlInk.withAlphaComponent(0.75)
        stackBadge.toolTip = "切换这一叠里的便签"
        stackBadge.isHidden = true
        stackBadge.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(closeButton)
        headerView.addSubview(plusButton)
        headerView.addSubview(stackBadge)

        // --- Bottom format bar (collapsible) ---
        formatBar = NSStackView()
        formatBar.orientation = .horizontal
        formatBar.alignment = .centerY
        formatBar.distribution = .fillEqually    // always fits the sheet's width exactly
        formatBar.spacing = 2
        formatBar.translatesAutoresizingMaskIntoConstraints = false
        formatBar.setHuggingPriority(.defaultLow, for: .horizontal)

        inkButton = InkButton()
        inkButton.target = self
        inkButton.action = #selector(showInkMenu(_:))
        inkButton.toolTip = "文字颜色"
        inkButton.setAccessibilityLabel("文字颜色")
        inkButton.translatesAutoresizingMaskIntoConstraints = false
        let inkWidth = inkButton.widthAnchor.constraint(equalToConstant: 22)
        inkWidth.priority = NSLayoutConstraint.Priority(200)
        NSLayoutConstraint.activate([inkWidth, inkButton.heightAnchor.constraint(equalToConstant: 20)])

        let items: [NSView] = [
            iconButton("bold", action: #selector(toggleBoldAction), tip: "加粗 (⌘B)"),
            iconButton("italic", action: #selector(toggleItalicAction), tip: "斜体 (⌘I)"),
            iconButton("underline", action: #selector(toggleUnderlineAction), tip: "下划线 (⌘U)"),
            iconButton("checklist", action: #selector(toggleChecklistAction), tip: "清单 (⇧⌘L)"),
            iconButton("textformat.size.smaller", action: #selector(decreaseFontSizeAction), tip: "减小字号 (⌘-)"),
            iconButton("textformat.size.larger", action: #selector(increaseFontSizeAction), tip: "增大字号 (⌘+)"),
            inkButton,
            iconButton("paintpalette", action: #selector(showPalette(_:)), tip: "颜色、背景图片与透明度"),
            iconButton("chevron.down", action: #selector(collapseBarAction), tip: "收起工具栏", pointSize: 9),
        ]
        items.forEach { formatBar.addArrangedSubview($0) }

        // Small floating chevron shown when the bar is collapsed.
        expandButton = iconButton("chevron.up", action: #selector(expandBarAction),
                                  tip: "展开工具栏", pointSize: 9)
        expandButton.alphaValue = 0
        expandButton.isHidden = true

        // --- Text view ---
        let scroll = BarlessScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false

        // TextKit 1 with a layout manager that draws round checkboxes.
        let storage = NSTextStorage()
        let layout = ChecklistLayoutManager()
        layout.fill = accent
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        textView = ChecklistTextView(frame: .zero, textContainer: container)
        textView.defaultTextColor = display.ink
        textView.checkedTextColor = display.checkedInk
        textView.isRichText = true
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.usesFontPanel = true
        textView.textContainerInset = Look.textInset
        let typing = display.typingAttributes(storedFont: defaultFont, title: true)
        textView.font = typing[.font] as? NSFont
        textView.typingAttributes = typing
        textView.insertionPointColor = display.ink
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.delegate = self
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textStorage?.delegate = self
        scroll.documentView = textView
        textView.fade = TextFade(height: 18, textView: textView, scroll: scroll)

        // --- Resize grip (bottom-right corner) ---
        resizeGrip = ResizeGripView(frame: .zero)
        resizeGrip.controller = self
        resizeGrip.toolTip = "拖动调整大小"
        resizeGrip.translatesAutoresizingMaskIntoConstraints = false

        // --- Corner grab area (page-curl handle) ---
        cornerGrab = CornerGrabView(frame: .zero)
        cornerGrab.controller = self
        cornerGrab.translatesAutoresizingMaskIntoConstraints = false

        // Frosted glass: the material blurs what lies behind the note, the
        // tint view lays the wash, the note's colour and the edges over it.
        glassMaterial = NSVisualEffectView(frame: sheetView.bounds)
        glassMaterial.material = .popover
        glassMaterial.blendingMode = .behindWindow
        glassMaterial.state = .active
        glassMaterial.maskImage = Self.roundedMask(radius: Look.radius)
        sheetView.addSubview(glassMaterial)
        glassTint = GlassTintView(frame: sheetView.bounds)
        sheetView.addSubview(glassTint)
        sheetView.addSubview(scroll)
        sheetView.addSubview(headerView)
        sheetView.addSubview(formatBar)
        sheetView.addSubview(expandButton)
        sheetView.addSubview(cornerGrab)
        sheetView.addSubview(resizeGrip)

        scrollBottomWithBar = scroll.bottomAnchor.constraint(equalTo: formatBar.topAnchor)
        scrollBottomNoBar = liftableBottom(scroll.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -4))

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: sheetView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: headerHeight),

            closeButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 5),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            plusButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -5),
            plusButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            stackBadge.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            stackBadge.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            scroll.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            scrollBottomWithBar,

            // Leave the bottom-left corner free for the dog-ear.
            formatBar.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 34),
            // …and the bottom-right corner for the resize grip.
            formatBar.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -StackLayout.resizeGripSide),
            liftableBottom(formatBar.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -3)),
            formatBar.heightAnchor.constraint(equalToConstant: 20),

            expandButton.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -StackLayout.resizeGripSide),
            liftableBottom(expandButton.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -3)),

            cornerGrab.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            liftableBottom(cornerGrab.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor)),
            cornerGrab.widthAnchor.constraint(equalToConstant: 32),
            cornerGrab.heightAnchor.constraint(equalToConstant: 32),

            resizeGrip.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            liftableBottom(resizeGrip.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor)),
            resizeGrip.widthAnchor.constraint(equalToConstant: StackLayout.resizeGripSide),
            resizeGrip.heightAnchor.constraint(equalToConstant: StackLayout.resizeGripSide),
        ])
        sheetView.controller = self
    }

    /// A stretchable rounded-rectangle mask (for the glass material).
    static func roundedMask(radius: CGFloat) -> NSImage {
        let r = max(0, radius)
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    // MARK: - Chrome shown on hover

    /// Close / new-sheet / toolbar controls show only while the pointer is
    /// over the note.
    func setChromeVisible(_ visible: Bool) {
        guard visible != chromeShown else { return }
        chromeShown = visible
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeButton.animator().alphaValue = visible ? 0.6 : 0
            plusButton.animator().alphaValue = visible ? 0.6 : 0
            expandButton.animator().alphaValue = visible ? 0.45 : 0
        }
    }

    /// A transparent, click-through overlay window that hosts the folded-over
    /// flap so it can hang past the sheet's edges.
    private func setupFlapWindow() {
        guard let window else { return }
        let fw = NSWindow(contentRect: window.frame, styleMask: [.borderless],
                          backing: .buffered, defer: true)
        fw.isOpaque = false
        fw.backgroundColor = .clear
        fw.hasShadow = false
        fw.ignoresMouseEvents = true
        fw.isReleasedWhenClosed = false
        fw.level = window.level
        fw.collectionBehavior = window.collectionBehavior
        fw.appearance = Self.paperAppearance
        let flapView = FlapView(frame: NSRect(origin: .zero, size: window.frame.size))
        flapView.autoresizingMask = [.width, .height]
        fw.contentView = flapView
        flapWindow = fw

        // The page lies flat until the mouse hovers over the corner.
        curl = CurlRenderer(sheet: sheetView, flap: flapView)
        curl.flapWindow = fw
        curl.onLift = { [weak self] lifted in self?.peekSheetBelow(lifted) }
    }

    private func iconButton(_ name: String, action: Selector, tip: String,
                            pointSize: CGFloat = 11) -> HoverButton {
        let button = HoverButton()
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: tip) {
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            button.image = image.withSymbolConfiguration(config) ?? image
            button.contentTintColor = controlInk
        } else {
            button.title = name
        }
        button.target = self
        button.action = action
        button.toolTip = tip
        button.translatesAutoresizingMaskIntoConstraints = false
        let width = button.widthAnchor.constraint(equalToConstant: 22)
        width.priority = NSLayoutConstraint.Priority(200)
        NSLayoutConstraint.activate([
            width,
            button.heightAnchor.constraint(equalToConstant: 20),
        ])
        return button
    }

    // MARK: - Collapsible format bar

    @objc func collapseBarAction() { setBarCollapsed(true, persist: true) }
    @objc func expandBarAction() { setBarCollapsed(false, persist: true) }

    func setBarCollapsed(_ collapsed: Bool, persist: Bool) {
        barCollapsed = collapsed
        updateContentVisibility()
        scrollBottomWithBar.isActive = false
        scrollBottomNoBar.isActive = false
        (collapsed ? scrollBottomNoBar : scrollBottomWithBar).isActive = true
        if persist { persistSoon() }
    }

    // MARK: - Stacking

    /// Show the sheet count in the header when this note sits in a stack;
    /// `below` is how many sheets lie under this one.
    func updateStackCount(_ count: Int, below: Int = 0) {
        stackBadge.isHidden = count < 2 && !isSpread
        stackBadge.image = NSImage(systemSymbolName: isSpread ? "arrow.down.right.and.arrow.up.left" : "square.on.square",
                                   accessibilityDescription: isSpread ? "收回" : "一叠")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        stackBadge.attributedTitle = NSAttributedString(string: isSpread ? " 收回" : " \(count)", attributes: [
            .font: isSpread ? NSFont.systemFont(ofSize: 10, weight: .medium)
                            : NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: controlInk.withAlphaComponent(0.75),
        ])
        stackBadge.toolTip = isSpread ? "收回这一叠 (Esc)" : "这一叠有 \(count) 张 · 点击切换"
        shutterView?.sheetCount = count
        if sheetView.sheetsBelow != below {
            sheetView.sheetsBelow = below
            let lift = sheetView.paperRect.minY - sheetView.bounds.minY
            for (constraint, base) in liftable { constraint.constant = base - lift }
            curl?.refresh()
        }
        isCovered = below < count - 1
    }

    /// Text and controls show unless the sheet is covered (and not being
    /// peeked at); hidden views take no clicks either.
    func updateContentVisibility() {
        let hidden = isCovered && !isPeekedAt
        textView.enclosingScrollView?.isHidden = hidden
        headerView.isHidden = hidden
        cornerGrab.isHidden = hidden
        resizeGrip.isHidden = hidden || isSpread
        plusButton.isHidden = isSpread
        formatBar.isHidden = barCollapsed || hidden
        expandButton.isHidden = !barCollapsed || hidden
        if !hidden, let window, window.isKeyWindow, !(window.firstResponder is NSTextView) {
            window.makeFirstResponder(textView)
        }
    }

    /// While this sheet's corner is up, the sheet under it shows its text.
    private func peekSheetBelow(_ on: Bool) {
        guard let stack = coordinator?.stackFrontToBack(of: self),
              let i = stack.firstIndex(where: { $0 === self }), i + 1 < stack.count else { return }
        stack[i + 1].isPeekedAt = on
    }

    private func liftableBottom(_ c: NSLayoutConstraint) -> NSLayoutConstraint {
        liftable.append((c, c.constant))
        return c
    }

    /// The number of open items, at the end of the title line.
    func updateOpenCount() {
        let open = Checklist.openCount(in: plainText)
        textView.cornerLabel = open > 0 ? NSAttributedString(string: "\(open)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: display.titleInk.withAlphaComponent(showsPicture ? CGFloat(PictureReadability.countOpacity) : 0.85),
        ]) : nil
    }

    /// The sheets of this stack, top first, each with its open items; picking
    /// one brings it to the top.
    @objc func showStackMenu(_ sender: NSButton) {
        if isSpread { coordinator?.endSpread(); return }
        makeStackMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    func makeStackMenu() -> NSMenu {
        let menu = NSMenu()
        guard let coordinator else { return menu }
        let tab = NSMutableParagraphStyle()
        tab.tabStops = [NSTextTab(textAlignment: .right, location: 240)]
        for c in coordinator.stackFrontToBack(of: self) {
            let title = Checklist.title(of: c.plainText)
            let open = Checklist.openCount(in: c.plainText)
            let item = NSMenuItem(title: "", action: #selector(stackMenuPicked(_:)), keyEquivalent: "")
            let label = NSMutableAttributedString(string: title.isEmpty ? "空白便签" : title,
                                                  attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: tab])
            if open > 0 {
                label.append(NSAttributedString(string: "\t\(open)", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: tab,
                ]))
            }
            item.attributedTitle = label
            item.representedObject = c
            item.target = self
            item.state = c === self ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let fan = NSMenuItem(title: "散开这一叠", action: #selector(spreadAction), keyEquivalent: "s")
        fan.keyEquivalentModifierMask = [.command, .option]
        fan.target = self
        menu.addItem(fan)
        return menu
    }

    @objc private func stackMenuPicked(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? NoteWindowController else { return }
        coordinator?.bringToTop(c)
    }

    @objc func spreadAction() { coordinator?.spreadStack(from: self) }
    @objc func newNoteOnStackAction() { coordinator?.newNote(stackedOn: self) }

    /// Windows (with their pre-drag origins) that move together when the
    /// header is dragged: every visible note stacked with this one.
    func beginStackDrag() -> [(NSWindow, NSPoint)] {
        isStackDragging = true
        let members = coordinator?.stackMembers(of: self) ?? [self]
        members.forEach { $0.isStackDragging = true }
        return members.compactMap { c in
            guard let w = c.window, w.isVisible else { return nil }
            return (w, w.frame.origin)
        }
    }

    /// Windows (with their frames) that resize together from the grip:
    /// every visible note stacked with this one. A resize is no drag: no
    /// snapping, piling or docking while or after it happens.
    func beginResize() -> [(NSWindow, NSRect)] {
        beginStackDrag().compactMap { w, _ in (w, w.frame) }
    }

    func endResize() {
        endStackDrag(moved: false)
        persistSoon()
    }

    func endStackDrag(moved: Bool) {
        let members = coordinator?.stackMembers(of: self) ?? [self]
        members.forEach { $0.isStackDragging = false }
        isStackDragging = false
        guard moved else { return }
        coordinator?.finishDrag(of: self, wholeStack: true)
    }

    // MARK: - Appearance

    func applyBackground() {
        let titleInk = Palette.titleInk(for: backgroundColor)
        if !titleInk.isClose(to: display.titleInk, tolerance: 0.002), let storage = textView?.textStorage {
            // The title shows in the note's colour: re-derive the shown
            // colours through the stored text.
            let stored = display.toStored(storage)
            display = DisplayStyle(titleInk: titleInk, defaultFont: defaultFont)
            storage.setAttributedString(display.toDisplay(stored, fallbackFont: defaultFont))
        }
        accent = Palette.accent(for: backgroundColor)
        (textView?.layoutManager as? ChecklistLayoutManager)?.fill = accent
        glassTint?.accent = accent
        shutterView?.family = Palette.family(of: backgroundColor)
        updateOpenCount()
        textView?.needsDisplay = true
        window?.invalidateShadow()
    }

    /// Whether the sheet shows a picture (its file could be read).
    var showsPicture: Bool { glassTint?.picture != nil }

    /// Shows the note's picture, or the frosted glass when it has none. The
    /// picture is opaque, so the material behind it is switched off.
    func applyPicture() {
        let shown = pictureName.flatMap { coordinator?.picture(named: $0) }
        glassTint?.picture = shown?.image
        glassTint?.veil = shown.map { CGFloat(PictureReadability.shownVeil(automatic: Double($0.veil), chosen: pictureVeil)) } ?? 0
        glassTint?.controlVeil = shown?.controlVeil ?? 0
        glassMaterial?.isHidden = shown != nil
        applyControlInk()
        (textView?.layoutManager as? ChecklistLayoutManager)?.stroke = shown != nil ? Look.pictureBoxStroke : Look.boxStroke
        updateOpenCount()
        textView?.needsDisplay = true
        window?.invalidateShadow()
    }

    /// The ink of the note's controls: grey on glass, darker on a picture.
    var controlInk: NSColor { showsPicture ? Look.pictureIconTint : Look.iconTint }

    /// Gives every control the ink the sheet calls for.
    func applyControlInk() {
        let ink = controlInk
        let icons = formatBar.arrangedSubviews.compactMap { $0 as? HoverButton }
            + [closeButton, plusButton, expandButton].compactMap { $0 }
        for button in icons where button.image != nil {
            button.contentTintColor = ink
        }
        stackBadge.contentTintColor = ink.withAlphaComponent(0.75)
        let title = NSMutableAttributedString(attributedString: stackBadge.attributedTitle)
        if title.length > 0 {
            title.addAttribute(.foregroundColor, value: ink.withAlphaComponent(0.75),
                               range: NSRange(location: 0, length: title.length))
            stackBadge.attributedTitle = title
        }
        resizeGrip.ink = ink
    }

    /// Re-render the sheet after a global style change (corner radius).
    func redrawChrome() {
        glassMaterial?.maskImage = Self.roundedMask(radius: Look.radius)
        glassTint?.needsDisplay = true
        curl?.refresh()
        window?.invalidateShadow()
    }

    /// A short-lived label at the bottom of the note ("已归档").
    func showToast(_ text: String) {
        toastView?.removeFromSuperview()
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = NSColor.white
        label.alignment = .center
        label.wantsLayer = true
        label.layer?.backgroundColor = Look.ink.withAlphaComponent(0.78).cgColor
        label.layer?.cornerRadius = 9
        label.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(label, positioned: .above, relativeTo: nil)
        let bottomInset: CGFloat = barCollapsed ? 14 : 30
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: sheetView.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor, constant: -bottomInset),
            label.heightAnchor.constraint(equalToConstant: 18),
            label.widthAnchor.constraint(equalToConstant: label.intrinsicContentSize.width + 20),
        ])
        toastView = label
        label.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; label.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak label] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; label?.animator().alphaValue = 0 },
                                                 completionHandler: { label?.removeFromSuperview() })
        }
    }

    // MARK: - Persistence

    /// Shows a note's content: its rich text, or — when another tool left
    /// the rich text empty — its plain `text`, styled like the note.
    private func loadContent(_ data: NoteData) {
        guard let storage = textView.textStorage else { return }
        if !data.rtfBase64.isEmpty,
           let rtf = Data(base64Encoded: data.rtfBase64),
           let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            storage.setAttributedString(display.toDisplay(attributed, fallbackFont: defaultFont))
        } else if let text = data.text {
            var body = textView.typingAttributes
            var title = body
            if storage.length > 0 {
                title = storage.attributes(at: 0, effectiveRange: nil)
                let second = (storage.string as NSString).range(of: "\n").location
                body = second != NSNotFound && second + 1 < storage.length
                    ? storage.attributes(at: second + 1, effectiveRange: nil) : title
            }
            for key in [NSAttributedString.Key.strikethroughStyle, .paragraphStyle] {
                title[key] = nil
                body[key] = nil
            }
            body[.foregroundColor] = textView.defaultTextColor
            if storage.length == 0 { title[.foregroundColor] = display.displayColor(for: nil, title: true) }
            storage.setAttributedString(Checklist.attributedText(
                fromPlain: text, title: title, body: body, style: textView.checklistStyle, titleGap: true))
        }
        updateOpenCount()
    }

    /// Takes content written by another tool. Where the note sits (frame,
    /// docking, stacking) stays as it is on screen.
    func apply(_ data: NoteData) {
        if data.rtfBase64 != diskRTF || data.rtfBase64.isEmpty {
            loadContent(data)
            diskRTF = data.rtfBase64
            updateInkButton()
        }
        if !data.background.nsColor.isClose(to: backgroundColor, tolerance: 0.002) {
            backgroundColor = data.background.nsColor
            applyBackground()
        }
        // A tool that leaves the picture out (it may not know the field)
        // does not take it off the note.
        if let picture = data.backgroundImage, picture != pictureName {
            pictureName = picture
            pictureVeil = data.backgroundImageVeil
            applyPicture()
        } else if let veil = data.backgroundImageVeil, veil != pictureVeil {
            pictureVeil = veil
            applyPicture()
        }
        opacity = data.opacity
        window?.alphaValue = CGFloat(opacity)
        decorations = data.decorations ?? []
        refreshStrip()
    }

    private func currentRTFBase64() -> String {
        guard let storage = textView.textStorage else { return "" }
        let stored = display.toStored(storage)
        let full = NSRange(location: 0, length: stored.length)
        guard let data = stored.rtf(from: full, documentAttributes: [:]) else { return "" }
        return data.base64EncodedString()
    }

    var noteData: NoteData {
        // A spread stack is saved as it lies when put back.
        let frame = coordinator?.restingFrame(of: self) ?? window?.frame ?? .zero
        return NoteData(
            id: id,
            rtfBase64: currentRTFBase64(),
            x: Double(frame.origin.x),
            y: Double(frame.origin.y),
            width: Double(frame.size.width),
            height: Double(frame.size.height),
            background: RGBA(backgroundColor),
            opacity: opacity,
            barCollapsed: barCollapsed,
            decorations: decorations,
            docked: isDocked,
            dockEdge: isDocked ? dockEdge.rawValue : nil,
            text: plainText,
            backgroundImage: pictureName,
            backgroundImageVeil: pictureName == nil ? nil : pictureVeil
        )
    }

    var plainText: String { textView.string }

    func persistSoon() { coordinator?.scheduleSave() }

    /// The content changed here (not just the position): it wins over an
    /// outside edit arriving before the next save.
    func contentChanged() {
        coordinator?.noteContentChanged(self)
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        lastEditAt = CACurrentMediaTime()
        updateInkButton()
        updateOpenCount()
        contentChanged()
    }

    // MARK: - NSTextStorageDelegate

    /// Keeps checklist items laid out as items (hanging indent, spacing).
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        Checklist.normalizeParagraphs(in: textStorage, range: editedRange, titleGap: true)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateInkButton()
    }

    // MARK: - NSWindowDelegate

    /// A click can raise a sheet from inside its stack: re-sort the pad.
    func windowDidBecomeKey(_ notification: Notification) {
        coordinator?.notePicked(self)
        coordinator?.refreshStackBadges()
    }

    func windowDidMove(_ notification: Notification) {
        // Programmatic moves (animations, shake, partner alignment) must not
        // re-trigger dock/snap checks — only genuine user drags do. A header
        // drag of the whole stack is finished by the header itself.
        if NSEvent.pressedMouseButtons & 1 != 0, !isStackDragging, !isAnimatingDock {
            coordinator?.noteMoved(self)
        }
        persistSoon()
    }

    func windowDidResize(_ notification: Notification) {
        curl?.refresh()
        persistSoon()
    }

    /// Closing only tears down this note's windows and timers. It never
    /// removes the note: AppKit also closes every window while quitting.
    func windowWillClose(_ notification: Notification) {
        collapseTimer?.invalidate()
        shakeTimer?.invalidate()
        curl?.cancelAnimation()
        flapWindow?.close()
        shutterWindow?.close()
        palettePopover?.close()
    }
}
