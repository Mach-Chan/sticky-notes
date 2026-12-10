import Foundation
@testable import StickyNotesCore

/// A fresh temporary folder per test.
func makeTempDir(_ name: String = #function) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("StickyNotesTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func sampleNote(_ id: String, x: Double = 100, y: Double = 200, docked: Bool? = false) -> NoteData {
    NoteData(id: id, rtfBase64: Data("{\\rtf1 \(id)}".utf8).base64EncodedString(),
             x: x, y: y, width: 330, height: 540,
             background: RGBA(r: 0.9412, g: 0.9333, b: 0.902, a: 1), opacity: 1,
             barCollapsed: true, decorations: [], docked: docked)
}

/// A notes file exactly as the first released version wrote it: unordered
/// keys, integer numbers, and the optional fields missing on older notes.
let legacyNotesJSON = """
[
  {
    "id" : "AAAAAAAA-0000-0000-0000-000000000001",
    "background" : { "r" : 0.9412, "a" : 1, "g" : 0.9333, "b" : 0.902 },
    "x" : 84, "height" : 540, "width" : 330, "docked" : true, "y" : 383,
    "barCollapsed" : true, "decorations" : [ ], "opacity" : 1,
    "rtfBase64" : "e1xydGYxIGhlbGxvfQ=="
  },
  {
    "id" : "AAAAAAAA-0000-0000-0000-000000000002",
    "rtfBase64" : "",
    "x" : 10.5, "y" : 20.25, "width" : 260, "height" : 260,
    "background" : { "r" : 0.8275, "g" : 0.8667, "b" : 0.902, "a" : 1 },
    "opacity" : 0.8
  },
  {
    "id" : "AAAAAAAA-0000-0000-0000-000000000003",
    "rtfBase64" : "",
    "x" : 1471, "y" : 263, "width" : 330, "height" : 540,
    "background" : { "r" : 0.9098, "g" : 0.8627, "b" : 0.7647, "a" : 1 },
    "opacity" : 1, "barCollapsed" : false, "docked" : false,
    "decorations" : [ { "id" : "D1", "kind" : "emoji", "emoji" : "📌", "fx" : 0.5, "fy" : 0.87 },
                      { "id" : "D2", "kind" : "tape", "fx" : 0.3, "fy" : 0.955 } ]
  }
]
"""
