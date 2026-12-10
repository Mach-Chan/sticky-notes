import Foundation
import Testing
@testable import StickyNotesCore

/// Another tool (a script, an assistant) rewriting notes.json while the app runs.
@Suite struct ExternalChangeTests {

    func write(_ notes: [NoteData], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]    // not the app's own formatting
        try encoder.encode(notes).write(to: url)
    }

    @Test func ownWritesAreNotExternalChanges() throws {
        let url = try makeTempDir().appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        try store.save([sampleNote("A")])
        #expect(store.checkForExternalChange() == .none)
        try store.save([sampleNote("A"), sampleNote("B")])
        #expect(store.checkForExternalChange() == .none)
    }

    @Test func anOutsideRewriteIsPickedUpOnce() throws {
        let url = try makeTempDir().appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        try store.save([sampleNote("A")])
        var edited = sampleNote("A")
        edited.text = "新内容"
        try write([edited, sampleNote("B")], to: url)
        #expect(store.checkForExternalChange() == .notes([edited, sampleNote("B")]))
        #expect(store.checkForExternalChange() == .none)
    }

    @Test func aHalfWrittenFileIsNeverAdopted() throws {
        let url = try makeTempDir().appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        try store.save([sampleNote("A")])
        try Data("[ { \"id\" : ".utf8).write(to: url)
        #expect(store.checkForExternalChange() == .unreadable)
        #expect(store.checkForExternalChange() == .unreadable)   // still waiting, still not adopted
        try write([sampleNote("B")], to: url)
        #expect(store.checkForExternalChange() == .notes([sampleNote("B")]))
    }

    @Test func savingOverAnUnmergedOutsideVersionKeepsItFirst() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        try store.save([sampleNote("A")])
        try write([sampleNote("theirs")], to: url)
        let theirs = try Data(contentsOf: url)
        try store.save([sampleNote("mine")])
        let kept = store.backups().filter { $0.lastPathComponent.contains("-external") }
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: kept[0]) == theirs)
    }

    @Test func savingOverAnUnreadableOutsideVersionKeepsACopy() throws {
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        try store.save([sampleNote("A")])
        let garbage = Data("not json".utf8)
        try garbage.write(to: url)
        try store.save([sampleNote("mine")])
        let copies = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("notes.unreadable-") }
        #expect(copies.count == 1)
        #expect(try Data(contentsOf: dir.appendingPathComponent(copies[0])) == garbage)
    }

    @Test func unchangedContentStillSkipsTheWrite() throws {
        let url = try makeTempDir().appendingPathComponent("notes.json")
        let store = NoteStore(fileURL: url)
        #expect(try store.save([sampleNote("A")]))
        #expect(try store.save([sampleNote("A")]) == false)
    }

    @Test func theTextCopyIsOptional() throws {
        let url = try makeTempDir().appendingPathComponent("notes.json")
        try Data(legacyNotesJSON.utf8).write(to: url)
        guard case .loaded(let notes, 0, nil) = NoteStore(fileURL: url).load() else {
            Issue.record("legacy file did not load"); return
        }
        #expect(notes.allSatisfy { $0.text == nil })
        // Older files stay byte-compatible: a missing text is not written.
        let encoded = String(decoding: try NoteStore.encode(notes), as: UTF8.self)
        #expect(!encoded.contains("\"text\""))
    }
}
