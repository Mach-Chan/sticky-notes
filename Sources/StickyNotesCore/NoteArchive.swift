import Foundation

/// Saves finished notes (PNG snapshot + plain text) into a dated archive
/// folder (`~/Documents/便利贴归档/<yyyy-MM-dd>/` in production) and keeps a
/// markdown digest of the day, `日报 <yyyy-MM-dd>.md`.
///
/// Layout and digest format are the ones earlier versions wrote:
/// `便签 HH.mm.ss.png` / `便签 HH.mm.ss.txt`; a second archive within the same
/// second gets `便签 HH.mm.ss-2.*` instead of overwriting the first.
public struct NoteArchive: Sendable {
    public let folderURL: URL

    public init(folderURL: URL) {
        self.folderURL = folderURL
    }

    public struct Entry: Equatable, Sendable {
        public let imageURL: URL?
        public let textURL: URL?
    }

    public func dayFolder(for date: Date) -> URL {
        folderURL.appendingPathComponent(Self.dayString(date), isDirectory: true)
    }

    /// Writes the snapshot and text. Returns nil when there was nothing to write.
    @discardableResult
    public func save(png: Data?, text: String, at date: Date = Date()) throws -> Entry? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard png != nil || !trimmed.isEmpty else { return nil }

        let dir = dayFolder(for: date)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let existing = Set(((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .map { ($0 as NSString).deletingPathExtension })
        let base = Self.uniqueBaseName(time: Self.timeString(date), existing: existing)

        var imageURL: URL?
        if let png {
            let url = dir.appendingPathComponent("\(base).png")
            try png.write(to: url, options: .atomic)
            imageURL = url
        }
        var textURL: URL?
        if !trimmed.isEmpty {
            let url = dir.appendingPathComponent("\(base).txt")
            try trimmed.write(to: url, atomically: true, encoding: .utf8)
            textURL = url
        }
        regenerateDailySummary(for: date)
        return Entry(imageURL: imageURL, textURL: textURL)
    }

    /// Rebuilds the day's digest from the archived texts. Returns nil when
    /// the day has no archived text yet.
    @discardableResult
    public func regenerateDailySummary(for date: Date = Date()) -> URL? {
        let day = Self.dayString(date)
        let dir = folderURL.appendingPathComponent(day, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil) else { return nil }

        let texts = files
            .filter { $0.pathExtension == "txt" && $0.lastPathComponent.hasPrefix("便签 ") }
            .sorted { Self.sortKey($0.deletingPathExtension().lastPathComponent)
                    < Self.sortKey($1.deletingPathExtension().lastPathComponent) }
            .map { url -> (time: String, text: String) in
                let base = url.deletingPathExtension().lastPathComponent
                let time = base
                    .replacingOccurrences(of: "便签 ", with: "")
                    .replacingOccurrences(of: ".", with: ":")
                return (time, (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            }
        guard !texts.isEmpty else { return nil }

        let out = dir.appendingPathComponent("日报 \(day).md")
        try? Self.summaryMarkdown(day: day, notes: texts)
            .write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    /// The digest text. Checklist lines (`☑` / `☐`) become markdown
    /// checkboxes; everything else is copied as-is.
    public static func summaryMarkdown(day: String, notes: [(time: String, text: String)]) -> String {
        var md = "# 便利贴日报 · \(day)\n\n共归档 \(notes.count) 张便签。\n"
        var doneCount = 0
        var todoCount = 0
        var sections = ""
        for note in notes {
            sections += "\n## \(note.time)\n\n"
            for line in note.text.components(separatedBy: .newlines) {
                switch Checklist.markdownLine(line) {
                case .done(let rest):
                    doneCount += 1
                    sections += "- [x] \(rest)\n"
                case .todo(let rest):
                    todoCount += 1
                    sections += "- [ ] \(rest)\n"
                case .plain:
                    sections += line + "\n"
                }
            }
        }
        if doneCount + todoCount > 0 {
            md += "清单完成 \(doneCount) / \(doneCount + todoCount) 项。\n"
        }
        return md + sections
    }

    /// `便签 HH.mm.ss`, or `便签 HH.mm.ss-N` when that name is taken.
    public static func uniqueBaseName(time: String, existing: Set<String>) -> String {
        let base = "便签 \(time)"
        guard existing.contains(base) else { return base }
        var n = 2
        while existing.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    /// Orders `便签 12.00.00` before `便签 12.00.00-2` before `便签 12.00.01`.
    static func sortKey(_ base: String) -> String {
        let parts = base.split(separator: "-", maxSplits: 1)
        let n = parts.count == 2 ? Int(parts[1]) ?? 0 : 1
        return "\(parts[0])#\(String(format: "%04d", n))"
    }

    public static func dayString(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    public static func timeString(_ date: Date) -> String { format(date, "HH.mm.ss") }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
