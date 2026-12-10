import AppKit
import StickyNotesCore
import UniformTypeIdentifiers

// The palette popover: colour, picture, opacity, corner radius, ink, defaults.
extension NoteWindowController {

    // MARK: - Palette popover

    @objc func showPalette(_ sender: NSButton) {
        if palettePopover == nil {
            let vc = PaletteViewController(note: self)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = true
            popover.appearance = Self.paperAppearance
            popover.contentViewController = vc
            palettePopover = popover
            paletteController = vc
        }
        guard let popover = palettePopover, !popover.isShown else { return }
        paletteController?.refresh()
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func setBackground(_ color: NSColor) {
        backgroundColor = color
        applyBackground()
        contentChanged()
    }

    func setOpacity(_ value: Double) {
        opacity = value
        window?.alphaValue = CGFloat(opacity)
        contentChanged()
    }

    // MARK: - Background picture

    /// 「选图片…」/「换一张…」: pick a picture file for this note.
    func choosePicture() {
        palettePopover?.close()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选一张图片作这张便签的背景"
        panel.prompt = "用作背景"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try setPicture(from: url)
        } catch {
            let alert = NSAlert()
            alert.messageText = "这张图片用不了"
            alert.informativeText = error as? PictureStore.ImportError == .cannotWrite
                ? "无法存进便签的数据文件夹。" : "文件读不出来，或不是图片。"
            alert.runModal()
        }
    }

    /// Copies the picture into the data folder and shows it on this note.
    /// The picture it replaces is deleted once no note uses it.
    func setPicture(from url: URL) throws {
        guard let coordinator else { return }
        let name = try coordinator.pictures.importPicture(from: url)
        guard name != pictureName else { return }
        pictureName = name
        pictureVeil = nil   // a new picture starts from the veil it needs
        applyPicture()
        contentChanged()
        coordinator.saveNow()
        coordinator.removeUnusedPictures()
    }

    /// 浓淡: the veil over the picture, set by hand (nil = automatic).
    func setPictureVeil(_ veil: Double?) {
        guard pictureName != nil, veil != pictureVeil else { return }
        pictureVeil = veil
        applyPicture()
        contentChanged()
    }

    /// The veil the picture is shown under now.
    var shownPictureVeil: Double { Double(glassTint?.veil ?? 0) }

    /// 「去掉」: back to the frosted sheet; the note is stored as before.
    func removePicture() {
        guard pictureName != nil else { return }
        pictureName = nil
        pictureVeil = nil
        applyPicture()
        contentChanged()
        coordinator?.saveNow()
        coordinator?.removeUnusedPictures()
    }
}

/// Content of the 🎨 popover: colour, opacity, corner radius, ink and the
/// defaults for new notes, laid out as a two-column form. Every swatch
/// shows the colour as it appears on the note.
final class PaletteViewController: NSViewController {
    private weak var note: NoteWindowController?
    private var backgroundSwatches: [SwatchButton] = []
    private var pictureSwatch: PictureSwatch!
    private var pictureButton: NSButton!
    private var removePictureButton: NSButton!
    private var strengthRow: NSStackView!
    private var strengthSlider: NSSlider!
    private var autoStrengthButton: NSButton!
    private var inkSwatches: [SwatchButton] = []
    private var opacitySlider: NSSlider!
    private var radiusSlider: NSSlider!
    private var familyPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!

    init(note: NoteWindowController) {
        self.note = note
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let container = NSView()

        // Colour: one dot per colour family, in the colour the note shows.
        let bgColumn = NSStackView()
        bgColumn.spacing = 6
        for (i, family) in ColorFamily.allCases.enumerated() {
            let swatch = SwatchButton(color: family.accent.nsColor)
            swatch.toolTip = family.name
            swatch.tag = i
            swatch.target = self
            swatch.action = #selector(presetPicked(_:))
            backgroundSwatches.append(swatch)
            bgColumn.addArrangedSubview(swatch)
        }

        // Picture: the note's own background picture (the colour still
        // sets the title and the dots).
        pictureSwatch = PictureSwatch()
        pictureSwatch.target = self
        pictureSwatch.action = #selector(choosePicture(_:))
        pictureSwatch.toolTip = "用一张图片当这张便签的背景"
        pictureButton = Self.smallButton("选图片…", target: self, action: #selector(choosePicture(_:)))
        removePictureButton = Self.smallButton("去掉", target: self, action: #selector(removePicture(_:)))
        removePictureButton.toolTip = "去掉图片，恢复毛玻璃"
        let pictureButtons = NSStackView(views: [pictureSwatch, pictureButton, removePictureButton])
        pictureButtons.spacing = 6
        pictureButtons.alignment = .centerY
        // 浓淡: how strongly the picture shows (the white veil over it,
        // reversed: right = more picture). 自动 returns to the veil the
        // picture needs for the text to read.
        strengthSlider = Self.slider(min: 1 - PictureReadability.chosenVeilRange.upperBound,
                                     max: 1 - PictureReadability.chosenVeilRange.lowerBound,
                                     target: self, action: #selector(strengthChanged(_:)))
        strengthSlider.toolTip = "图片显示的浓淡：往右图片更清楚，往左更淡、字更清楚"
        autoStrengthButton = Self.smallButton("自动", target: self, action: #selector(autoStrength(_:)))
        autoStrengthButton.toolTip = "恢复按图片自动定的浓淡（保证字看得清）"
        strengthRow = NSStackView(views: [Self.hint("淡"), strengthSlider, Self.hint("浓"), autoStrengthButton])
        strengthRow.spacing = 6
        strengthRow.alignment = .centerY
        let pictureRow = NSStackView(views: [pictureButtons, strengthRow])
        pictureRow.orientation = .vertical
        pictureRow.alignment = .leading
        pictureRow.spacing = 8

        opacitySlider = Self.slider(min: 0.35, max: 1.0, target: self, action: #selector(opacityChanged(_:)))
        radiusSlider = Self.slider(min: 0, max: Double(Look.maxRadius), target: self, action: #selector(radiusChanged(_:)))
        let radiusRow = NSStackView(views: [radiusSlider, Self.hint("所有便签")])
        radiusRow.spacing = 8

        // Ink: recommended text colors, as they show (the default ink shows
        // near-black).
        let inkRow = NSStackView()
        inkRow.spacing = 6
        for (i, ink) in Palette.inkPresets.enumerated() {
            let shown = note?.display.displayColor(for: ink.color, title: false) ?? ink.color
            let swatch = SwatchButton(color: shown)
            swatch.toolTip = ink.name
            swatch.tag = i
            swatch.target = self
            swatch.action = #selector(inkPicked(_:))
            inkSwatches.append(swatch)
            inkRow.addArrangedSubview(swatch)
        }
        let inkColumn = NSStackView(views: [inkRow, Self.hint("作用于选中文字，或之后输入的文字")])
        inkColumn.orientation = .vertical
        inkColumn.alignment = .leading
        inkColumn.spacing = 4

        // Defaults for new notes.
        familyPopup = NSPopUpButton()
        familyPopup.controlSize = .small
        familyPopup.font = NSFont.systemFont(ofSize: 11)
        familyPopup.addItem(withTitle: "系统字体")
        familyPopup.menu?.addItem(.separator())
        // Show localized names (苹方-简), matching what the font panel shows,
        // and keep the raw family name for lookups.
        let fm = NSFontManager.shared
        let families = fm.availableFontFamilies
            .map { (raw: $0, display: fm.localizedName(forFamily: $0, face: nil)) }
            .sorted { $0.display.localizedCompare($1.display) == .orderedAscending }
        for family in families {
            familyPopup.addItem(withTitle: family.display)
            familyPopup.lastItem?.representedObject = family.raw
        }
        familyPopup.target = self
        familyPopup.action = #selector(defaultFontChanged(_:))
        familyPopup.translatesAutoresizingMaskIntoConstraints = false
        familyPopup.widthAnchor.constraint(equalToConstant: 142).isActive = true

        sizePopup = NSPopUpButton()
        sizePopup.controlSize = .small
        sizePopup.font = NSFont.systemFont(ofSize: 11)
        [10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 36].forEach { sizePopup.addItem(withTitle: "\($0)") }
        sizePopup.target = self
        sizePopup.action = #selector(defaultFontChanged(_:))

        let defaultBGButton = Self.smallButton("当前颜色设为默认", target: self,
                                               action: #selector(setDefaultBackground(_:)))
        defaultBGButton.toolTip = "之后新建的便签使用当前颜色"
        let fontRow = NSStackView(views: [familyPopup, sizePopup])
        fontRow.spacing = 6
        let defaultsColumn = NSStackView(views: [fontRow, defaultBGButton])
        defaultsColumn.orientation = .vertical
        defaultsColumn.alignment = .leading
        defaultsColumn.spacing = 6

        let bgLabel = Self.label("颜色"), inkLabel = Self.label("文字")
        let pictureLabel = Self.label("图片")
        let defaultsLabel = Self.label("新便签")
        let form = NSGridView(views: [
            [bgLabel, bgColumn],
            [pictureLabel, pictureRow],
            [Self.label("透明度"), opacitySlider],
            [Self.label("圆角"), radiusRow],
            [Self.separator(), NSGridCell.emptyContentView],
            [inkLabel, inkColumn],
            [Self.separator(), NSGridCell.emptyContentView],
            [defaultsLabel, defaultsColumn],
        ])
        form.rowSpacing = 12
        form.columnSpacing = 12
        form.column(at: 0).xPlacement = .trailing
        form.rowAlignment = .firstBaseline
        for i in [4, 6] { form.row(at: i).mergeCells(in: NSRange(location: 0, length: 2)) }
        // Section labels line up with the first row of their (taller) content.
        let anchors: [(NSTextField, NSView)] = [
            (bgLabel, backgroundSwatches[0]), (pictureLabel, pictureSwatch),
            (inkLabel, inkSwatches[0]), (defaultsLabel, familyPopup),
        ]
        for (label, anchor) in anchors {
            form.cell(for: label)?.yPlacement = .none
            label.centerYAnchor.constraint(equalTo: anchor.centerYAnchor).isActive = true
        }
        for i in [0, 1, 5, 7] {
            form.row(at: i).yPlacement = .top
            form.row(at: i).rowAlignment = .none
        }
        form.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(form)
        NSLayoutConstraint.activate([
            form.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            form.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            form.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            form.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
        ])
        view = container
    }

    /// Sync controls with the note's current state before showing.
    func refresh() {
        _ = view
        guard let note else { return }
        let family = Palette.family(of: note.backgroundColor)
        for (i, s) in backgroundSwatches.enumerated() {
            s.isSelected = ColorFamily.allCases[i] == family
        }
        pictureSwatch.picture = note.glassTint.picture
        pictureSwatch.isSelected = note.pictureName != nil
        pictureButton.title = note.pictureName == nil ? "选图片…" : "换一张…"
        removePictureButton.isHidden = note.pictureName == nil
        strengthRow.isHidden = note.pictureName == nil
        strengthSlider.doubleValue = 1 - note.shownPictureVeil
        autoStrengthButton.isEnabled = note.pictureVeil != nil
        let ink = note.inkButton.color
        for s in inkSwatches {
            s.isSelected = s.color.isClose(to: ink)
        }
        opacitySlider.doubleValue = note.opacity
        radiusSlider.doubleValue = Double(Look.radius)
        let current = NoteDefaults.font
        selectFamily(of: current)
        sizePopup.selectItem(withTitle: "\(Int(current.pointSize))")
        if sizePopup.indexOfSelectedItem < 0 { sizePopup.selectItem(withTitle: "15") }
    }

    // MARK: Actions

    /// Stores the family's colour, unless the note already has a colour
    /// of that family (then nothing changes).
    @objc private func presetPicked(_ sender: NSButton) {
        guard ColorFamily.allCases.indices.contains(sender.tag), let note else { return }
        let family = ColorFamily.allCases[sender.tag]
        if Palette.family(of: note.backgroundColor) != family {
            note.setBackground(family.storedColor.nsColor)
        }
        refresh()
    }

    @objc private func choosePicture(_ sender: Any?) {
        note?.choosePicture()
    }

    @objc private func removePicture(_ sender: Any?) {
        note?.removePicture()
        refresh()
    }

    @objc private func strengthChanged(_ sender: NSSlider) {
        note?.setPictureVeil(((1 - sender.doubleValue) * 100).rounded() / 100)
        autoStrengthButton.isEnabled = note?.pictureVeil != nil
    }

    @objc private func autoStrength(_ sender: Any?) {
        note?.setPictureVeil(nil)
        refresh()
    }

    @objc private func opacityChanged(_ sender: NSSlider) {
        note?.setOpacity(sender.doubleValue)
    }

    @objc private func radiusChanged(_ sender: NSSlider) {
        NoteDefaults.setCornerRadius(CGFloat(sender.doubleValue))
        note?.coordinator?.redrawAllSheets()
    }

    @objc private func inkPicked(_ sender: NSButton) {
        guard Palette.inkPresets.indices.contains(sender.tag) else { return }
        note?.applyTextColor(Palette.inkPresets[sender.tag].color)
        for (i, s) in inkSwatches.enumerated() { s.isSelected = i == sender.tag }
    }

    @objc private func setDefaultBackground(_ sender: NSButton) {
        guard let note else { return }
        NoteDefaults.setBackground(note.backgroundColor)
        let original = sender.title
        sender.title = "已设为默认 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak sender] in sender?.title = original }
    }

    /// Takes effect immediately for notes created afterwards.
    @objc private func defaultFontChanged(_ sender: Any?) {
        let size = CGFloat(Int(sizePopup.titleOfSelectedItem ?? "15") ?? 15)
        let font: NSFont
        if familyPopup.indexOfSelectedItem > 0,
           let family = familyPopup.selectedItem?.representedObject as? String,
           let picked = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            font = picked
        } else {
            font = NSFont.systemFont(ofSize: size)
        }
        NoteDefaults.setFont(font)
    }

    /// Select the item whose RAW family name matches; falls back to 系统字体.
    private func selectFamily(of current: NSFont) {
        let isSystem = current.fontName == NSFont.systemFont(ofSize: current.pointSize).fontName
        if !isSystem, let family = current.familyName,
           let index = (0..<familyPopup.numberOfItems).first(where: {
               (familyPopup.item(at: $0)?.representedObject as? String) == family
           }) {
            familyPopup.selectItem(at: index)
        } else {
            familyPopup.selectItem(at: 0)
        }
    }

    // MARK: Building blocks

    private static func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        return label
    }

    private static func hint(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 10.5)
        label.textColor = .tertiaryLabelColor
        return label
    }

    private static func smallButton(_ title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 11)
        return button
    }

    private static func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    private static func slider(min: Double, max: Double, target: AnyObject, action: Selector) -> NSSlider {
        let slider = NSSlider(value: min, minValue: min, maxValue: max, target: target, action: action)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        return slider
    }
}

/// A round colour swatch that shows a ring when it is the current choice.
final class SwatchButton: NSButton {
    let color: NSColor
    var isSelected = false { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }

    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryPushIn)
        (cell as? NSButtonCell)?.highlightsBy = []
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    private func path(in rect: NSRect) -> NSBezierPath { NSBezierPath(ovalIn: rect) }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = 3
        let body = path(in: bounds.insetBy(dx: inset, dy: inset))
        color.setFill()
        body.fill()
        NSColor.black.withAlphaComponent(hovering || isHighlighted ? 0.22 : 0.12).setStroke()
        body.lineWidth = 1
        body.stroke()
        if isSelected {
            let ring = path(in: bounds.insetBy(dx: 0.75, dy: 0.75))
            Look.ink.withAlphaComponent(0.7).setStroke()
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }
}

/// The note's picture as a small rounded tile (a dashed frame with a
/// picture glyph while the note has none). Clicking it picks a picture.
final class PictureSwatch: NSButton {
    var picture: NSImage? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryPushIn)
        (cell as? NSButtonCell)?.highlightsBy = []
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 40),
            heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let tile = bounds.insetBy(dx: 3, dy: 3)
        let path = NSBezierPath(roundedRect: tile, xRadius: 4, yRadius: 4)
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let scale = max(tile.width / picture.size.width, tile.height / picture.size.height)
            let size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
            picture.draw(in: NSRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2,
                                    width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        } else {
            NSColor.white.withAlphaComponent(0.6).setFill()
            path.fill()
            Look.boxStroke.setStroke()
            path.lineWidth = 1
            path.setLineDash([3, 2], count: 2, phase: 0)
            path.stroke()
            if let glyph = NSImage(systemSymbolName: "photo", accessibilityDescription: "图片")?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular)) {
                let tinted = NSImage(size: glyph.size, flipped: false) { r in
                    glyph.draw(in: r)
                    Look.iconTint.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: tile.midX - glyph.size.width / 2, y: tile.midY - glyph.size.height / 2,
                                       width: glyph.size.width, height: glyph.size.height))
            }
        }
        if isSelected {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 6, yRadius: 6)
            Look.ink.withAlphaComponent(0.7).setStroke()
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }
}
