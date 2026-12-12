#if os(macOS)
import Foundation

/// SIGNING PLACEHOLDERS — must match the app's SigningPlaceholders and the
/// embedded LaunchDaemon plist before Developer ID signing / notarization.
enum HelperIdentity {
    static let teamID = "YOUR_TEAM_ID"
    static let helperBundleID = "com.example.macos-rufus.helper"
    static let machServiceName = helperBundleID
    static let appBundleID = "com.example.macos-rufus"
}
#endif
