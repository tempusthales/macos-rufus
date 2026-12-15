#if os(macOS)
import Foundation
import RufusCore

/// Re-reads diskutil and applies SafetyChecks. This is the root-side gate that
/// upstream's `rufus_worker.py` is missing around line 106.
enum DiskValidator {
    static func validatedLiveDisk(matching claimed: DiskIdentity, imageSize: UInt64) throws -> DiskIdentity {
        let listedData = try run(["/usr/sbin/diskutil", "list", "-plist", "external", "physical"])
        let listed = try DiskPlistParser.wholeDisks(fromListPlist: listedData)

        let liveData = try run(["/usr/sbin/diskutil", "info", "-plist", claimed.bsdName])
        let live = try DiskPlistParser.diskIdentity(fromInfoPlist: liveData)

        let rootData = try run(["/usr/sbin/diskutil", "info", "-plist", "/"])
        let boot = try DiskPlistParser.bootWholeDiskBSDName(fromRootInfoPlist: rootData)

        switch SafetyChecks.validateTarget(
            claimed: claimed,
            live: live,
            bootBSDName: boot,
            imageSize: imageSize,
            listedExternalPhysical: listed
        ) {
        case .success:
            return live
        case .failure(let failure):
            throw failure
        }
    }

    static func run(_ args: [String], check: Bool = true) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: args[0])
        proc.arguments = Array(args.dropFirst())
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        let data = try readAll(from: out.fileHandleForReading)
        if check && proc.terminationStatus != 0 {
            let message = String(data: (try? readAll(from: err.fileHandleForReading)) ?? Data(), encoding: .utf8) ?? ""
            throw FlashEngineError.commandFailed(args.joined(separator: " "), message)
        }
        return data
    }

    private static func readAll(from handle: FileHandle) throws -> Data {
        if #available(macOS 10.15.4, *) {
            return try handle.readToEnd() ?? Data()
        }
        return handle.availableData
    }
}

enum FlashEngineError: Error, CustomStringConvertible {
    case commandFailed(String, String)
    case missingWimlib
    case cancelled
    case io(String)

    var description: String {
        switch self {
        case .commandFailed(let cmd, let msg): return "Command failed (\(cmd)): \(msg)"
        case .missingWimlib: return WimlibSupport.missingMessage(wimSize: 0)
        case .cancelled: return "Cancelled"
        case .io(let s): return s
        }
    }
}
#endif
