import Foundation
import Testing
@testable import StickyNotesCore

@Suite struct NoteArchiveTests {
    let noon: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 9; c.hour = 12; c.minute = 3; c.second = 22
        return Calendar.current.date(from: c)!
    }()

    @Test func writesSnapshotTextAndDigestInTheDayFolder() throws {
        let archive = NoteArchive(folderURL: try makeTempDir())
        let entry = try archive.save(png: Data([0x89, 0x50]), text: "  ☐ 买牛奶\n☑ 写周报  \n", at: noon)
        let day = archive.dayFolder(for: noon)
        #expect(day.lastPathComponent == "2026-12-09")
        #expect(entry?.imageURL?.lastPathComponent == "便签 12.03.22.png")
        #expect(entry?.textURL?.lastPathComponent == "便签 12.03.22.txt")
        #expect(try String(contentsOf: entry!.textURL!, encoding: .utf8) == "☐ 买牛奶\n☑ 写周报")
        let digest = try String(contentsOf: day.appendingPathComponent("日报 2026-12-09.md"), encoding: .utf8)
        #expect(digest == """
        # 便利贴日报 · 2026-12-09

        共归档 1 张便签。
        清单完成 1 / 2 项。

        ## 12:03:22

        - [ ] 买牛奶
        - [x] 写周报

        """)
    }

    @Test func sameSecondArchivesDoNotOverwriteEachOther() throws {
        let archive = NoteArchive(folderURL: try makeTempDir())
        let a = try archive.save(png: nil, text: "first", at: noon)
        let b = try archive.save(png: nil, text: "second", at: noon)
        let c = try archive.save(png: nil, text: "third", at: noon)
        #expect(a?.textURL?.lastPathComponent == "便签 12.03.22.txt")
        #expect(b?.textURL?.lastPathComponent == "便签 12.03.22-2.txt")
        #expect(c?.textURL?.lastPathComponent == "便签 12.03.22-3.txt")
        let digest = try String(contentsOf: archive.regenerateDailySummary(for: noon)!, encoding: .utf8)
        #expect(digest.contains("共归档 3 张便签。"))
        let first = digest.range(of: "first")!.lowerBound
        let second = digest.range(of: "second")!.lowerBound
        let third = digest.range(of: "third")!.lowerBound
        #expect(first < second && second < third)
    }

    @Test func emptyNoteWithoutSnapshotWritesNothing() throws {
        let archive = NoteArchive(folderURL: try makeTempDir())
        #expect(try archive.save(png: nil, text: " \n ", at: noon) == nil)
        #expect(archive.regenerateDailySummary(for: noon) == nil)
    }

    /// Digest produced from archive folders written by the original version.
    @Test func digestOfAnExistingArchiveFolder() throws {
        let root = try makeTempDir()
        let day = root.appendingPathComponent("2026-12-08", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try "周末安排\n☐ 买菜".write(to: day.appendingPathComponent("便签 18.00.05.txt"), atomically: true, encoding: .utf8)
        try "早会".write(to: day.appendingPathComponent("便签 09.15.00.txt"), atomically: true, encoding: .utf8)
        try Data().write(to: day.appendingPathComponent("便签 09.15.00.png"))
        try "unrelated".write(to: day.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let archive = NoteArchive(folderURL: root)
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 8; c.hour = 20
        let url = try #require(archive.regenerateDailySummary(for: Calendar.current.date(from: c)!))
        #expect(url.lastPathComponent == "日报 2026-12-08.md")
        #expect(try String(contentsOf: url, encoding: .utf8) == """
        # 便利贴日报 · 2026-12-08

        共归档 2 张便签。
        清单完成 0 / 1 项。

        ## 09:15:00

        早会

        ## 18:00:05

        周末安排
        - [ ] 买菜

        """)
    }

    @Test func uniqueNames() {
        #expect(NoteArchive.uniqueBaseName(time: "08.00.00", existing: []) == "便签 08.00.00")
        #expect(NoteArchive.uniqueBaseName(time: "08.00.00", existing: ["便签 08.00.00"]) == "便签 08.00.00-2")
        #expect(NoteArchive.uniqueBaseName(time: "08.00.00",
                                           existing: ["便签 08.00.00", "便签 08.00.00-2"]) == "便签 08.00.00-3")
        #expect(NoteArchive.sortKey("便签 12.00.00") < NoteArchive.sortKey("便签 12.00.00-2"))
        #expect(NoteArchive.sortKey("便签 12.00.00-2") < NoteArchive.sortKey("便签 12.00.00-10"))
        #expect(NoteArchive.sortKey("便签 12.00.00-10") < NoteArchive.sortKey("便签 12.00.01"))
    }
}
