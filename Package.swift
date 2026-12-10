// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "StickyNotes",
    platforms: [.macOS(.v13)],
    targets: [
        // Persistence, archive, geometry and text logic: no windows, fully tested.
        .target(
            name: "StickyNotesCore",
            path: "Sources/StickyNotesCore"
        ),
        // The AppKit app.
        .executableTarget(
            name: "StickyNotes",
            dependencies: ["StickyNotesCore"],
            path: "Sources/StickyNotes",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "StickyNotesCoreTests",
            dependencies: ["StickyNotesCore"],
            path: "Tests/StickyNotesCoreTests",
            resources: [.copy("Resources")]
        ),
    ]
)
