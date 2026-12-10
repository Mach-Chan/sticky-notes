import Foundation
import Testing
@testable import StickyNotesCore

@Suite struct NoteStoreTests {

    @Test func missingFileIsFirstLaunch() throws {
        let dir = try makeTempDir()
        let store = NoteStore(fileURL: dir.appendingPathComponent("notes.json"))
        #expect(store.load() == .noFile)
    }

    @Test func readsTheLegacyFormat() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        try Data(legacyNotesJSON.utf8).write(to: url)
        guard case .loaded(let notes, let dropped, let copy) = NoteStore(fileURL: url).load() else {
            Issue.record("legacy file did not load"); return
        }
        #expect(dropped == 0 && copy == nil)
        #expect(notes.map(\.id) == ["AAAAAAAA-0000-0000-0000-000000000001",
                                    "AAAAAAAA-0000-0000-0000-000000000002",
                                    "AAAAAAAA-0000-0000-0000-000000000003"])
        #expect(notes[0].docked == true && notes[0].frame == CGRect(x: 84, y: 383, width: 330, height: 540))
        #expect(notes[0].rtfBase64 == "e1xydGYxIGhlbGxvfQ==")
        #expect(notes[1].barCollapsed == nil && notes[1].decorations == nil && notes[1].docked == nil)
        #expect(notes[1].x == 10.5 && notes[1].opacity == 0.8)
        #expect(notes[2].decorations?.count == 2 && notes[2].decorations?[1].emoji == nil)
    }

    @Test func roundTripsEveryField() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        var a = sampleNote("A")
        a.decorations = [DecorationData(id: "s", kind: "emoji", emoji: "⭐️", fx: 0.25, fy: 0.75)]
        a.barCollapsed = nil
        let notes = [a, sampleNote("B", docked: true)]
        try NoteStore(fileURL: url).save(notes)
        guard case .loaded(let back, 0, nil) = NoteStore(fileURL: url).load() else {
            Issue.record("round trip failed"); return
        }
        #expect(back == notes)
    }

    @Test func unreadableFileIsPreservedNotOverwritten() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let garbage = Data("{ this is not a notes list".utf8)
        try garbage.write(to: url)
        let store = NoteStore(fileURL: url)
        guard case .unreadable(let copy?, _) = store.load() else {
            Issue.record("expected unreadable with a preserved copy"); return
        }
        #expect(try Data(contentsOf: copy) == garbage)
        #expect(copy.lastPathComponent.hasPrefix("notes.unreadable-"))
        // Saving afterwards replaces notes.json, but the copy survives and a
        // backup of the unreadable file is taken first.
        try store.save([sampleNote("new")])
        #expect(try Data(contentsOf: copy) == garbage)
        #expect(store.backups().count == 1)
        #expect(try Data(contentsOf: store.backups()[0]) == garbage)
    }

    @Test func onlyTheBrokenNoteIsSkipped() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let good = String(decoding: try NoteStore.encode([sampleNote("good")]), as: UTF8.self)
        let mixed = good.replacingOccurrences(of: "\n]", with: ",\n  { \"id\": \"broken\" }\n]")
        try Data(mixed.utf8).write(to: url)
        guard case .loaded(let notes, let dropped, let copy?) = NoteStore(fileURL: url).load() else {
            Issue.record("expected a partial load"); return
        }
        #expect(notes.map(\.id) == ["good"])
        #expect(dropped == 1)
        #expect(String(decoding: try Data(contentsOf: copy), as: UTF8.self).contains("broken"))
    }

    @Test func backsUpBeforeFirstWriteAndBeforeShrinking() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        try NoteStore(fileURL: url).save([sampleNote("A"), sampleNote("B")])

        let store = NoteStore(fileURL: url)
        _ = store.load()
        try store.save([sampleNote("A"), sampleNote("B"), sampleNote("C")])   // first write: launch backup
        #expect(store.backups().count == 1)
        try store.save([sampleNote("A"), sampleNote("B"), sampleNote("C", x: 5)])  // same count: none
        #expect(store.backups().count == 1)
        try store.save([sampleNote("A")])                                     // shrink: backup
        #expect(store.backups().count == 2)
        #expect(store.backups().last!.lastPathComponent.hasSuffix("-shrink.json"))
        let shrunkFrom = try JSONDecoder().decode([NoteData].self, from: Data(contentsOf: store.backups().last!))
        #expect(shrunkFrom.count == 3)
    }

    @Test func identicalContentIsNotRewritten() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let notes = [sampleNote("A")]
        try NoteStore(fileURL: url).save(notes)
        let store = NoteStore(fileURL: url)
        _ = store.load()
        #expect(try store.save(notes) == false)
        #expect(store.backups().isEmpty)
    }

    @Test func keepsOnlyTheNewestBackups() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        try NoteStore(fileURL: url).save([sampleNote("seed")])
        var t = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<6 {
            let store = NoteStore(fileURL: url, maxBackups: 3, now: { t })
            try store.save([sampleNote("n\(i)")])
            t += 60
        }
        let store = NoteStore(fileURL: url, maxBackups: 3)
        #expect(store.backups().count == 3)
    }

    @Test func tornNotesCanBeRestoredNewestFirst() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("torn.json")
        let torn = TornNoteStore(fileURL: url, capacity: 2)
        torn.push(sampleNote("1"))
        torn.push(sampleNote("2"))
        torn.push(sampleNote("3"))
        let reopened = TornNoteStore(fileURL: url, capacity: 2)
        #expect(reopened.entries.map(\.note.id) == ["2", "3"])
        #expect(reopened.popLatest()?.id == "3")
        #expect(TornNoteStore(fileURL: url).popLatest()?.id == "2")
        #expect(TornNoteStore(fileURL: url).isEmpty)
    }

    @Test func secondInstanceCannotTakeTheLock() throws {
        let dir = try makeTempDir()
        var first: InstanceLock? = InstanceLock(directory: dir)
        #expect(first != nil)
        #expect(InstanceLock(directory: dir) == nil)
        first = nil
        #expect(InstanceLock(directory: dir) != nil)
    }

    /// Real-data compatibility check, run on demand against a COPY of a real
    /// notes file: `STICKYNOTES_COMPAT_FIXTURE=/path/to/copy.json swift test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STICKYNOTES_COMPAT_FIXTURE"] != nil))
    func realNotesFileLoadsAndRoundTripsLosslessly() throws {
        let source = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STICKYNOTES_COMPAT_FIXTURE"]!)
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        try FileManager.default.copyItem(at: source, to: url)
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [[String: Any]]
        guard case .loaded(let notes, 0, nil) = NoteStore(fileURL: url).load() else {
            Issue.record("real file did not load cleanly"); return
        }
        #expect(notes.count == original.count)
        let store = NoteStore(fileURL: url)
        _ = store.load()
        try store.save(notes)
        let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [[String: Any]]
        #expect(NSArray(array: rewritten).isEqual(to: original))
    }
}
