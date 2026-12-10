import AppKit
import StickyNotesCore

// `--print-environment` shows where this build would keep its notes, archive
// and preferences, then exits without opening a window.
if CommandLine.arguments.contains("--print-environment") {
    print(AppEnvironment.current.summary)
    exit(0)
}

let app = NSApplication.shared
#if DEBUG
// Scripted runs (DebugScenario.swift) stay out of sight: no Dock icon.
app.setActivationPolicy(Scenario.name == nil ? .regular : .accessory)
Scenario.prepare()
#else
app.setActivationPolicy(.regular)
#endif

let delegate = AppDelegate()
app.delegate = delegate
app.mainMenu = buildMainMenu(appName: "便利贴")

// Font panel changes should apply to the key note's text view; wire the
// shared font manager into the standard responder-chain flow.
NSFontManager.shared.target = nil

app.run()
