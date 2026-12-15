#if os(macOS)
import SwiftUI

/// SIGNING PLACEHOLDER — Gilbert replaces these before Developer ID signing / notarization.
enum SigningPlaceholders {
    /// Apple Developer Team ID (10 characters). Replace before distribution.
    static let teamID = "YOUR_TEAM_ID"
    /// Main app bundle id. Replace before distribution.
    static let appBundleID = "com.example.macos-rufus"
    /// Privileged helper / LaunchDaemon bundle id. Replace before distribution.
    static let helperBundleID = "com.example.macos-rufus.helper"
    /// XPC Mach service name exposed by the helper (usually matches helper bundle id).
    static let xpcServiceName = helperBundleID
    /// Filename only — must match the file copied to Contents/Library/LaunchDaemons/
    /// and the argument to `SMAppService.daemon(plistName:)`.
    static let helperLaunchDaemonPlistName = "com.example.macos-rufus.helper.plist"
}

@main
struct MacosRufusApp: App {
    @StateObject private var session: FlashSession

    init() {
        // Construct the @MainActor session inside init so Swift 5.9/6 concurrency
        // checking accepts StateObject wrapping (inline default can fail isolation).
        _session = StateObject(wrappedValue: FlashSession())
    }

    var body: some Scene {
        WindowGroup("macos-rufus") {
            ContentView()
                .environmentObject(session)
                .frame(minWidth: 640, minHeight: 520)
        }
    }
}
#endif
