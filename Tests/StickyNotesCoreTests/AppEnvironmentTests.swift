import Foundation
import Testing
@testable import StickyNotesCore

@Suite struct AppEnvironmentTests {
    let prodID = AppEnvironment.productionBundleID

    @Test func productionBundleUsesTheRealLocations() throws {
        let env = try AppEnvironment.resolve(environment: [:], bundleIdentifier: prodID, infoDictionary: [:])
        #expect(env.isProduction)
        #expect(env.dataDirectory == AppEnvironment.productionDataDirectory)
        #expect(env.archiveDirectory == AppEnvironment.productionArchiveDirectory)
        #expect(env.preferencesFile == nil)
        #expect(env.remindersEnabled && env.launchAtLoginAvailable)
    }

    @Test func everyOtherBuildIsSandboxed() throws {
        for id in [nil, "com.smallpluggins.stickynotes.preview", "com.example.other"] {
            let env = try AppEnvironment.resolve(environment: [:], bundleIdentifier: id, infoDictionary: [:])
            #expect(!env.isProduction)
            #expect(env.dataDirectory.path.contains("StickyNotes-sandbox"))
            #expect(env.archiveDirectory.path.contains("StickyNotes-sandbox"))
            #expect(env.preferencesFile != nil)
            #expect(!env.remindersEnabled && !env.launchAtLoginAvailable)
        }
    }

    @Test func sandboxHomeMirrorsTheRealLayout() throws {
        let home = try makeTempDir()
        let env = try AppEnvironment.resolve(environment: ["STICKYNOTES_HOME": home.path],
                                             bundleIdentifier: prodID, infoDictionary: [:])
        #expect(!env.isProduction)
        #expect(env.notesFileURL.path == home.appendingPathComponent("StickyNotes/notes.json").standardizedFileURL.path)
        #expect(env.archiveDirectory.lastPathComponent == "便利贴归档")
        #expect(env.preferencesFile?.lastPathComponent == "preferences.plist")
        #expect(!env.launchAtLoginAvailable)
    }

    @Test func infoPlistHomeAndReminderFlags() throws {
        let env = try AppEnvironment.resolve(
            environment: [:], bundleIdentifier: "com.smallpluggins.stickynotes.preview",
            infoDictionary: ["StickyNotesHome": "~/便利贴预览数据", "StickyNotesReminders": true])
        #expect(env.dataDirectory.path.hasSuffix("便利贴预览数据/StickyNotes"))
        #expect(env.remindersEnabled)
        let off = try AppEnvironment.resolve(environment: ["STICKYNOTES_REMINDERS": "0"],
                                             bundleIdentifier: prodID, infoDictionary: [:])
        #expect(!off.remindersEnabled)
    }

    @Test func sandboxRefusesProductionFolders() {
        let real = AppEnvironment.productionDataDirectory.path
        #expect(throws: AppEnvironment.ConfigurationError.self) {
            try AppEnvironment.resolve(environment: ["STICKYNOTES_DATA_DIR": real],
                                       bundleIdentifier: nil, infoDictionary: [:])
        }
        #expect(throws: AppEnvironment.ConfigurationError.self) {
            try AppEnvironment.resolve(environment: ["STICKYNOTES_ARCHIVE_DIR": AppEnvironment.productionArchiveDirectory.path + "/"],
                                       bundleIdentifier: "com.smallpluggins.stickynotes.preview", infoDictionary: [:])
        }
    }

    @Test func filePreferencesPersist() throws {
        let url = try makeTempDir().appendingPathComponent("p/preferences.plist")
        FilePreferenceStore(url: url).set(13.5, forKey: "cornerRadius")
        #expect(FilePreferenceStore(url: url).object(forKey: "cornerRadius") as? Double == 13.5)
        #expect(FilePreferenceStore(url: url).object(forKey: "missing") == nil)
    }
}
