import Foundation

/// Panecake is a fork of AltTab 10.12.0 with its own bundle identifier. On first launch, it copies the user's AltTab
/// settings and usage stats, so switching apps keeps the shortcuts and appearance the user already configured
enum LegacySettingsImport {
    static let doneKey = "legacySettingsImportDone"
    private static let legacyBundleIdentifier = "com.lwouis.alt-tab-macos"
    /// state of AltTab's updater and crash reporter, which Panecake doesn't ship
    private static let excludedKeyPrefixes = ["SU", "MSAppCenter", "NSWindow Frame SU", "updatePolicy", "crashPolicy"]

    static func importIfNeeded() {
        guard UserDefaults.standard.object(forKey: doneKey) == nil else { return }
        copyDomain(legacyBundleIdentifier, App.bundleIdentifier)
        copyDomain(legacyBundleIdentifier + ".usage", App.bundleIdentifier + ".usage")
        markDone()
    }

    /// resetting settings must not bring the AltTab settings back on next launch
    static func markDone() {
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    private static func copyDomain(_ from: String, _ to: String) {
        guard let legacy = UserDefaults.standard.persistentDomain(forName: from), !legacy.isEmpty else { return }
        let kept = legacy.filter { entry in !excludedKeyPrefixes.contains { entry.key.hasPrefix($0) } }
        let existing = UserDefaults.standard.persistentDomain(forName: to) ?? [:]
        UserDefaults.standard.setPersistentDomain(kept.merging(existing) { _, current in current }, forName: to)
        Logger.info { "Imported \(kept.count) settings from \(from)" }
    }
}
