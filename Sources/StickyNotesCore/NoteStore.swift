import Foundation

/// Reads and writes `notes.json`.
///
/// Safety rules, because the notes exist only here:
/// - A file that cannot be read is never overwritten: a copy is set aside
///   (`notes.unreadable-<time>.json`) before anything else happens.
/// - Notes that fail to decode individually are skipped, and the original
///   file is copied aside (`notes.partial-<time>.json`) so nothing is lost.
/// - Before the first write of a session, and before any write that would
///   leave fewer notes than the file holds, the current file is copied into
///   `backups/`. The newest `maxBackups` copies are kept.
/// - Writes are atomic, and identical content is not rewritten.
public final class NoteStore {
    public enum LoadResult: Equatable {
        /// No notes file yet (first launch).
        case noFile
        /// `dropped` notes could not be decoded; the original file was
        /// copied to `preservedCopy` before continuing.
        case loaded([NoteData], dropped: Int, preservedCopy: URL?)
        /// The file is not a notes list at all; it was copied aside.
        case unreadable(preservedCopy: URL?, reason: String)
    }

    public let fileURL: URL
    public var directory: URL { fileURL.deletingLastPathComponent() }
    public var backupsDirectory: URL { directory.appendingPathComponent("backups", isDirectory: true) }
    public let maxBackups: Int

    /// Result of looking at the file for changes made by someone else.
    public enum ExternalChange: Equatable {
        case none
        /// The file now holds these notes (written by another tool).
        case notes([NoteData])
        /// The file changed but cannot be read right now (maybe mid-write).
        case unreadable
    }

    private let now: () -> Date
    private var lastWritten: Data?
    /// Bytes of the file as this store last read or wrote them.
    private var lastSeen: Data?
    private var lastStamp: FileStamp?
    private var lastCount: Int?
    private var wroteThisSession = false

    public init(fileURL: URL, maxBackups: Int = 30, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.maxBackups = maxBackups
        self.now = now
    }

    // MARK: Load

    public func load() -> LoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return .noFile }
        guard let data = try? Data(contentsOf: fileURL) else {
            return .unreadable(preservedCopy: preserve(suffix: "unreadable"), reason: "无法读取文件")
        }
        lastSeen = data
        lastStamp = FileStamp(fileURL)
        let elements: [LossyNote]
        do {
            elements = try JSONDecoder().decode([LossyNote].self, from: data)
        } catch {
            return .unreadable(preservedCopy: preserve(suffix: "unreadable"), reason: "文件内容不是便签列表")
        }
        let notes = elements.compactMap(\.note)
        let dropped = elements.count - notes.count
        var copy: URL?
        if dropped > 0 {
            copy = preserve(suffix: "partial")
        } else {
            // Unchanged content will not be rewritten on the first save.
            lastWritten = data
        }
        lastCount = elements.count
        return .loaded(notes, dropped: dropped, preservedCopy: copy)
    }

    // MARK: Save

    /// Writes the notes. Returns false when the content was unchanged and
    /// nothing was written.
    @discardableResult
    public func save(_ notes: [NoteData]) throws -> Bool {
        let data = try Self.encode(notes)
        let fm = FileManager.default
        let onDisk = fm.fileExists(atPath: fileURL.path) ? try? Data(contentsOf: fileURL) : nil
        let changedOutside = onDisk != nil && onDisk != lastSeen
        if data == lastWritten, !changedOutside { return false }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if let onDisk {
            if changedOutside {
                // Someone else wrote the file and it was not merged in:
                // keep their version before replacing it.
                if (try? JSONDecoder().decode([LossyNote].self, from: onDisk)) == nil {
                    _ = preserve(suffix: "unreadable")
                } else {
                    backupCurrentFile(reason: "external")
                }
            } else if !wroteThisSession {
                backupCurrentFile(reason: "launch")
            } else if let lastCount, notes.count < lastCount {
                backupCurrentFile(reason: "shrink")
            }
        }
        try data.write(to: fileURL, options: .atomic)
        lastWritten = data
        lastSeen = data
        lastStamp = FileStamp(fileURL)
        lastCount = notes.count
        wroteThisSession = true
        return true
    }

    // MARK: Changes from outside

    /// Looks for a version of the file written by another tool since this
    /// store last read or wrote it. Cheap when nothing changed (one stat).
    public func checkForExternalChange() -> ExternalChange {
        let stamp = FileStamp(fileURL)
        guard stamp != lastStamp else { return .none }
        guard let data = try? Data(contentsOf: fileURL) else { return stamp == nil ? .none : .unreadable }
        if data == lastSeen {
            lastStamp = stamp
            return .none
        }
        guard let elements = try? JSONDecoder().decode([LossyNote].self, from: data) else {
            return .unreadable   // try again on the next check; never acted upon
        }
        let notes = elements.compactMap(\.note)
        if notes.count < elements.count { _ = preserve(suffix: "partial") }
        lastSeen = data
        lastStamp = stamp
        lastWritten = data
        lastCount = elements.count
        return .notes(notes)
    }

    public static func encode(_ notes: [NoteData]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(notes)
    }

    // MARK: Backups

    /// Copies the current notes file into `backups/`. Returns the copy.
    @discardableResult
    public func backupCurrentFile(reason: String) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return nil }
        try? fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let target = uniqueURL(in: backupsDirectory, base: "notes-\(Self.stamp(now()))-\(reason)", ext: "json")
        guard (try? fm.copyItem(at: fileURL, to: target)) != nil else { return nil }
        pruneBackups()
        return target
    }

    public func backups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("notes-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func pruneBackups() {
        let all = backups()
        guard all.count > maxBackups else { return }
        for url in all.prefix(all.count - maxBackups) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Copies the current file next to itself under a new name.
    private func preserve(suffix: String) -> URL? {
        let target = uniqueURL(in: directory, base: "notes.\(suffix)-\(Self.stamp(now()))", ext: "json")
        return (try? FileManager.default.copyItem(at: fileURL, to: target)) != nil ? target : nil
    }

    private func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-\(n).\(ext)")
            n += 1
        }
        return candidate
    }

    static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}

/// Modification date and size: enough to notice a rewrite without reading.
private struct FileStamp: Equatable {
    let modified: Date
    let size: Int

    init?(_ url: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? Int else { return nil }
        self.modified = modified
        self.size = size
    }
}

/// Decodes one array element without failing the whole list.
private struct LossyNote: Decodable {
    let note: NoteData?
    init(from decoder: Decoder) throws {
        note = try? NoteData(from: decoder)
    }
}

/// Recently torn-off notes, kept so a tear can be undone
/// (「文件 → 恢复刚撕下的便签」). Stored as `torn.json` next to the notes.
public final class TornNoteStore {
    public struct Entry: Codable, Equatable, Sendable {
        public var tornAt: Date
        public var note: NoteData
    }

    public let fileURL: URL
    public let capacity: Int
    public private(set) var entries: [Entry]

    public init(fileURL: URL, capacity: Int = 30) {
        self.fileURL = fileURL
        self.capacity = capacity
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let list = try? decoder.decode([Entry].self, from: data) {
            entries = list
        } else {
            entries = []
        }
    }

    public var isEmpty: Bool { entries.isEmpty }

    public func push(_ note: NoteData, at date: Date = Date()) {
        entries.append(Entry(tornAt: date, note: note))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        write()
    }

    /// Removes and returns the most recently torn note.
    public func popLatest() -> NoteData? {
        guard let last = entries.popLast() else { return nil }
        write()
        return last.note
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// An exclusive advisory lock on the data folder, so two running copies
/// never write the same `notes.json` over each other.
public final class InstanceLock {
    private let fd: Int32
    public let url: URL

    /// Returns nil when another process already holds the lock.
    public init?(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(".lock")
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        self.fd = fd
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
