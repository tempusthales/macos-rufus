#if os(macOS)
import Foundation

/// Shared XPC contract between the app and the privileged helper.
///
/// Duplicated into both targets via the Xcode project (see `project.yml`).
/// Keep method signatures identical — NSXPCInterface is selector-based.
@objc public protocol RufusHelperXPCProtocol: NSObjectProtocol {
    func startFlash(requestJSON: Data, reply: @escaping (Bool, String?) -> Void)
    func fetchProgress(reply: @escaping (Data?) -> Void)
    func cancelFlash(reply: @escaping () -> Void)
}
#endif
