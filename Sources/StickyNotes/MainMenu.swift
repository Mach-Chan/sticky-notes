import AppKit
import StickyNotesCore

/// Builds the application menu bar. Format actions target `nil` so they travel
/// the responder chain to whichever note window is currently key.
func buildMainMenu(appName: String) -> NSMenu {
    let mainMenu = NSMenu()

    // App menu
    let appItem = NSMenuItem()
    mainMenu.addItem(appItem)
    let appMenu = NSMenu()
    appItem.submenu = appMenu
    appMenu.addItem(withTitle: "关于 \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    if AppEnvironment.current.launchAtLoginAvailable {
        appMenu.addItem(withTitle: "开机时启动", action: #selector(AppDelegate.toggleLaunchAtLogin(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
    }
    appMenu.addItem(withTitle: "隐藏 \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    appMenu.addItem(withTitle: "退出 \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

    // File menu
    let fileItem = NSMenuItem()
    mainMenu.addItem(fileItem)
    let fileMenu = NSMenu(title: "文件")
    fileItem.submenu = fileMenu
    let newItem = NSMenuItem(title: "新建便利贴", action: #selector(AppDelegate.newNote(_:)), keyEquivalent: "n")
    fileMenu.addItem(newItem)
    fileMenu.addItem(withTitle: "保存便签截图到归档", action: #selector(NoteWindowController.archiveNoteAction(_:)), keyEquivalent: "s")
    fileMenu.addItem(withTitle: "查看今日归档日报", action: #selector(AppDelegate.openDailySummary(_:)), keyEquivalent: "d")
    fileMenu.addItem(withTitle: "打开归档文件夹", action: #selector(AppDelegate.openArchiveFolder(_:)), keyEquivalent: "")
    fileMenu.addItem(.separator())
    // One switch: spreads the key note's stack, or puts back the stack
    // that is spread out, whichever note is key.
    let spreadItem = NSMenuItem(title: "散开这一叠", action: #selector(AppDelegate.toggleSpread(_:)), keyEquivalent: "s")
    spreadItem.keyEquivalentModifierMask = [.command, .option]
    fileMenu.addItem(spreadItem)
    fileMenu.addItem(.separator())
    fileMenu.addItem(withTitle: "撕下便利贴", action: #selector(NoteWindowController.closeNoteAction(_:)), keyEquivalent: "w")
    let restoreItem = NSMenuItem(title: "恢复撕下的便签", action: #selector(AppDelegate.restoreTornNote(_:)), keyEquivalent: "t")
    restoreItem.keyEquivalentModifierMask = [.command, .shift]
    fileMenu.addItem(restoreItem)

    // Edit menu (standard NSTextView selectors)
    let editItem = NSMenuItem()
    mainMenu.addItem(editItem)
    let editMenu = NSMenu(title: "编辑")
    editItem.submenu = editMenu
    editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(redo)
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    let pastePlain = NSMenuItem(title: "粘贴并匹配样式", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
    pastePlain.keyEquivalentModifierMask = [.command, .option, .shift]
    editMenu.addItem(pastePlain)
    editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

    // Format menu
    let formatItem = NSMenuItem()
    mainMenu.addItem(formatItem)
    let formatMenu = NSMenu(title: "格式")
    formatItem.submenu = formatMenu
    formatMenu.addItem(withTitle: "加粗", action: #selector(NoteWindowController.toggleBoldAction), keyEquivalent: "b")
    formatMenu.addItem(withTitle: "斜体", action: #selector(NoteWindowController.toggleItalicAction), keyEquivalent: "i")
    formatMenu.addItem(withTitle: "下划线", action: #selector(NoteWindowController.toggleUnderlineAction), keyEquivalent: "u")
    let checklistItem = NSMenuItem(title: "清单", action: #selector(NoteWindowController.toggleChecklistAction), keyEquivalent: "l")
    checklistItem.keyEquivalentModifierMask = [.command, .shift]
    formatMenu.addItem(checklistItem)
    formatMenu.addItem(withTitle: "勾选 / 取消勾选", action: #selector(NoteWindowController.toggleItemAction), keyEquivalent: "\r")
    formatMenu.addItem(withTitle: "清除已勾选", action: #selector(NoteWindowController.clearCheckedAction), keyEquivalent: "")
    formatMenu.addItem(.separator())
    formatMenu.addItem(withTitle: "增大字号", action: #selector(NoteWindowController.increaseFontSizeAction), keyEquivalent: "+")
    // ⌘= works too, so no Shift is needed on keyboards where + sits on =.
    let biggerAlias = NSMenuItem(title: "增大字号", action: #selector(NoteWindowController.increaseFontSizeAction), keyEquivalent: "=")
    biggerAlias.isHidden = true
    biggerAlias.allowsKeyEquivalentWhenHidden = true
    formatMenu.addItem(biggerAlias)
    formatMenu.addItem(withTitle: "减小字号", action: #selector(NoteWindowController.decreaseFontSizeAction), keyEquivalent: "-")
    formatMenu.addItem(.separator())
    formatMenu.addItem(withTitle: "显示字体面板", action: #selector(NSFontManager.orderFrontFontPanel(_:)), keyEquivalent: "t")
    // Display only: each note keeps the fonts it is stored in.
    formatMenu.addItem(.separator())
    formatMenu.addItem(withTitle: "便签用系统字体显示", action: #selector(AppDelegate.toggleSystemFont(_:)), keyEquivalent: "")

    return mainMenu
}
