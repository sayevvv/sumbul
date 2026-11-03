import Foundation

/// Builds before 1.0 ran as `com.local.mynotch` and kept notes in `Application Support/MyNotch`.
/// Carries that data over once, before any service reads its settings, and never overwrites newer data.
@MainActor
public enum LegacyDataMigration {
    private static let legacyBundleID = "com.local.mynotch"
    private static let legacyFolderName = "MyNotch"
    private static let doneKey = "MyNotch.didMigrateLegacyData"

    public static func runIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        migrateDefaults(into: defaults)
        migrateSupportFolder()
        defaults.set(true, forKey: doneKey)
    }

    private static func migrateDefaults(into defaults: UserDefaults) {
        guard Bundle.main.bundleIdentifier != legacyBundleID,
              let legacy = UserDefaults(suiteName: legacyBundleID)?.persistentDomain(forName: legacyBundleID) else {
            return
        }
        for (key, value) in legacy where key.hasPrefix("MyNotch.") && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    private static func migrateSupportFolder() {
        let manager = FileManager.default
        let legacyFolder = NotesStore.supportDirectory
            .deletingLastPathComponent()
            .appendingPathComponent(legacyFolderName, isDirectory: true)
        guard manager.fileExists(atPath: legacyFolder.path),
              !manager.fileExists(atPath: NotesStore.supportDirectory.path) else {
            return
        }
        try? manager.moveItem(at: legacyFolder, to: NotesStore.supportDirectory)
    }
}
