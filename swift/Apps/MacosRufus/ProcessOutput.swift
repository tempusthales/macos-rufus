#if os(macOS)
import Foundation

enum ProcessOutput {
    /// Read all available bytes from a pipe handle without using the deprecated
    /// `readDataToEndOfFile()` API (unavailable / noisy under newer SDKs).
    static func readAll(from handle: FileHandle) throws -> Data {
        if #available(macOS 10.15.4, *) {
            return try handle.readToEnd() ?? Data()
        }
        return handle.availableData
    }
}
#endif
