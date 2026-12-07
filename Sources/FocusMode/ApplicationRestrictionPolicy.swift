import Foundation

enum ApplicationRestrictionPolicy {
    static let restrictableAppleBundleIdentifiers: Set<String> = [
        "com.apple.Safari",
        "com.apple.Music",
        "com.apple.iCal",
        "com.apple.Notes",
        "com.apple.reminders"
    ]

    static func isEligibleForFocusMode(bundleIdentifier: String) -> Bool {
        !bundleIdentifier.hasPrefix("com.apple.") || restrictableAppleBundleIdentifiers.contains(bundleIdentifier)
    }
}
