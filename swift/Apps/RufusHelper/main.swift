#if os(macOS)
import Foundation

/// Privileged helper entry point.
///
/// Registered via SMAppService as a LaunchDaemon and exposes an XPC Mach
/// service. All destructive work validates the target disk from live
/// `diskutil` data — never trusts the app's BSD node alone.
let delegate = HelperXPCDelegate()
let listener = NSXPCListener(machServiceName: HelperIdentity.machServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
#endif
