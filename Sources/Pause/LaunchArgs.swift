import Foundation

/// Testing switches given on the command line (`open Pause.app --args -debugWorkSeconds 70`).
/// Only the command line counts: a value saved in Pause's settings by mistake is ignored.
enum LaunchArgs {
    static let keys = ["debugWorkSeconds", "showPopover", "popoverTab", "openSettings", "previewNudge", "poseProbe"]
    private static let values = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)

    static func string(_ key: String) -> String? {
        if let s = values[key] as? String { return s }
        return (values[key] as? NSNumber)?.stringValue
    }

    static func bool(_ key: String) -> Bool {
        if let b = values[key] as? Bool { return b }
        guard let s = string(key)?.lowercased() else { return false }
        return ["yes", "true", "1"].contains(s)
    }

    static func int(_ key: String) -> Int {
        if let n = values[key] as? NSNumber { return n.intValue }
        return Int(string(key) ?? "") ?? 0
    }

    /// Removes any of these switches that ended up saved for good.
    static func clearSaved() {
        guard let id = Bundle.main.bundleIdentifier,
              let saved = UserDefaults.standard.persistentDomain(forName: id) else { return }
        for key in keys where saved[key] != nil { UserDefaults.standard.removeObject(forKey: key) }
    }
}
