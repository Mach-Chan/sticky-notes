import Foundation

/// Key–value storage for the small set of app-wide preferences
/// (new-note defaults, corner radius). `UserDefaults` conforms as-is.
public protocol PreferenceStore: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
}

extension UserDefaults: PreferenceStore {}

/// Preferences kept in a property list next to the notes, so a sandboxed
/// build keeps everything it owns inside one folder.
public final class FilePreferenceStore: PreferenceStore {
    private let url: URL
    private var values: [String: Any]

    public init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            values = dict
        } else {
            values = [:]
        }
    }

    public func object(forKey defaultName: String) -> Any? { values[defaultName] }

    public func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
        guard let data = try? PropertyListSerialization.data(fromPropertyList: values,
                                                             format: .xml, options: 0) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Where this copy of the app keeps its state.
///
/// Only the packaged production app (bundle id `com.smallpluggins.stickynotes`)
/// uses the real locations. Every other build — `swift run`, a preview
/// bundle, a test bundle — is redirected into a sandbox folder, so it can
/// never read or overwrite the real notes, archive or preferences.
///
/// Overrides, highest priority first:
/// - `STICKYNOTES_HOME=<dir>`: sandbox root (environment variable)
/// - `StickyNotesHome` in Info.plist: sandbox root baked into a preview bundle
/// - `STICKYNOTES_DATA_DIR` / `STICKYNOTES_ARCHIVE_DIR`: individual folders
/// - `STICKYNOTES_REMINDERS=0|1` or Info.plist `StickyNotesReminders`
///
/// A sandbox root `<home>` mirrors the real layout:
/// `<home>/StickyNotes/notes.json`, `<home>/StickyNotes/preferences.plist`,
/// `<home>/便利贴归档/<date>/…`.
public struct AppEnvironment: Sendable {
    public static let productionBundleID = "com.smallpluggins.stickynotes"
    public static let dataFolderName = "StickyNotes"
    public static let archiveFolderName = "便利贴归档"

    /// "production" or "sandbox".
    public let kind: String
    public let bundleIdentifier: String?
    public let dataDirectory: URL
    public let archiveDirectory: URL
    /// nil = the bundle's own `UserDefaults` domain (production only);
    /// otherwise a property list inside the sandbox.
    public let preferencesFile: URL?
    public let remindersEnabled: Bool
    public let launchAtLoginAvailable: Bool

    public var isProduction: Bool { kind == "production" }
    public var notesFileURL: URL { dataDirectory.appendingPathComponent("notes.json") }

    /// Created on first use, so merely resolving (or printing) the
    /// environment never opens any preferences domain.
    public func makePreferenceStore() -> PreferenceStore {
        preferencesFile.map { FilePreferenceStore(url: $0) } ?? UserDefaults.standard
    }

    public static let current: AppEnvironment = {
        do {
            return try resolve(environment: ProcessInfo.processInfo.environment,
                               bundleIdentifier: Bundle.main.bundleIdentifier,
                               infoDictionary: Bundle.main.infoDictionary ?? [:])
        } catch {
            FileHandle.standardError.write(Data("StickyNotes: \(error)\n".utf8))
            exit(78)   // EX_CONFIG
        }
    }()

    public struct ConfigurationError: Error, CustomStringConvertible {
        public let description: String
    }

    public static var productionDataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(dataFolderName, isDirectory: true)
    }

    public static var productionArchiveDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(archiveFolderName, isDirectory: true)
    }

    public static func resolve(environment env: [String: String],
                        bundleIdentifier: String?,
                        infoDictionary info: [String: Any]) throws -> AppEnvironment {
        func path(_ raw: String) -> URL {
            URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
                .standardizedFileURL
        }
        func nonEmpty(_ s: String?) -> String? {
            guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return s
        }

        let isProductionBundle = bundleIdentifier == productionBundleID
        let home = nonEmpty(env["STICKYNOTES_HOME"]) ?? nonEmpty(info["StickyNotesHome"] as? String)
        let dataOverride = nonEmpty(env["STICKYNOTES_DATA_DIR"])
        let archiveOverride = nonEmpty(env["STICKYNOTES_ARCHIVE_DIR"])
        let useProduction = isProductionBundle && home == nil
            && dataOverride == nil && archiveOverride == nil

        let kind: String
        let dataDirectory: URL
        let archiveDirectory: URL
        let preferencesFile: URL?

        if useProduction {
            kind = "production"
            dataDirectory = productionDataDirectory
            archiveDirectory = productionArchiveDirectory
            preferencesFile = nil
        } else {
            kind = "sandbox"
            // Without an explicit root, fall back to a per-build folder that
            // is never the production one.
            let root = home.map(path) ?? FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("StickyNotes-sandbox", isDirectory: true)
                .appendingPathComponent(sandboxName(for: bundleIdentifier), isDirectory: true)
            dataDirectory = dataOverride.map(path)
                ?? root.appendingPathComponent(dataFolderName, isDirectory: true)
            archiveDirectory = archiveOverride.map(path)
                ?? root.appendingPathComponent(archiveFolderName, isDirectory: true)
            preferencesFile = dataDirectory.appendingPathComponent("preferences.plist")

            // Interlock: a sandboxed build must never be pointed at real data.
            if env["STICKYNOTES_ALLOW_PRODUCTION_DATA"] != "1" {
                let realData = productionDataDirectory.standardizedFileURL.resolvingSymlinksInPath()
                let realArchive = productionArchiveDirectory.standardizedFileURL.resolvingSymlinksInPath()
                for dir in [dataDirectory, archiveDirectory] {
                    let resolved = dir.standardizedFileURL.resolvingSymlinksInPath()
                    if resolved.path == realData.path || resolved.path == realArchive.path {
                        throw ConfigurationError(description:
                            "refusing to use the production folder \(resolved.path) from a non-production build")
                    }
                }
            }
        }

        var reminders = useProduction
        if let flag = info["StickyNotesReminders"] as? Bool { reminders = flag }
        if let raw = nonEmpty(env["STICKYNOTES_REMINDERS"]) { reminders = raw == "1" }

        return AppEnvironment(kind: kind,
                              bundleIdentifier: bundleIdentifier,
                              dataDirectory: dataDirectory,
                              archiveDirectory: archiveDirectory,
                              preferencesFile: preferencesFile,
                              remindersEnabled: reminders,
                              launchAtLoginAvailable: useProduction)
    }

    private static func sandboxName(for bundleIdentifier: String?) -> String {
        guard let id = bundleIdentifier, !id.isEmpty else { return "dev" }
        return id.replacingOccurrences(of: "/", with: "_")
    }

    /// Printed by `StickyNotes --print-environment`, so a build can be
    /// checked before it is ever launched.
    public var summary: String {
        """
        kind=\(kind)
        bundleIdentifier=\(bundleIdentifier ?? "(none)")
        dataDirectory=\(dataDirectory.path)
        notesFile=\(notesFileURL.path)
        archiveDirectory=\(archiveDirectory.path)
        preferences=\(preferencesFile?.path ?? "UserDefaults(\(bundleIdentifier ?? "-"))")
        reminders=\(remindersEnabled ? "on" : "off")
        launchAtLogin=\(launchAtLoginAvailable ? "available" : "unavailable")
        """
    }
}
