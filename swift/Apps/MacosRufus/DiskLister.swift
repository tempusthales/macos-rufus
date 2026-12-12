#if os(macOS)
import Foundation
import RufusCore

/// Lists external physical disks via `diskutil` (unprivileged).
struct DiskLister {
    func listExternalPhysicalDisks() throws -> [DiskIdentity] {
        let listData = try runDiskutil(["list", "-plist", "external", "physical"])
        let names = try DiskPlistParser.wholeDisks(fromListPlist: listData)
        return try names.map { name in
            let info = try runDiskutil(["info", "-plist", name])
            return try DiskPlistParser.diskIdentity(fromInfoPlist: info)
        }
    }

    func bootWholeDiskBSDName() throws -> String {
        let data = try runDiskutil(["info", "-plist", "/"])
        return try DiskPlistParser.bootWholeDiskBSDName(fromRootInfoPlist: data)
    }

    private func runDiskutil(_ args: [String]) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        proc.arguments = args
        let out = Pipe()
        let err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        let data = try ProcessOutput.readAll(from: out.fileHandleForReading)
        if proc.terminationStatus != 0 {
            let message = String(data: (try? ProcessOutput.readAll(from: err.fileHandleForReading)) ?? Data(), encoding: .utf8) ?? ""
            throw DiskListerError.diskutilFailed(message)
        }
        return data
    }
}

enum DiskListerError: Error {
    case diskutilFailed(String)
}

enum ISOMounter {
    struct Mounted {
        var mountPoint: String
        var device: String
    }

    static func mount(_ url: URL) throws -> Mounted {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        proc.arguments = ["attach", "-plist", "-nobrowse", "-readonly", url.path]
        let out = Pipe()
        proc.standardOutput = out
        try proc.run()
        proc.waitUntilExit()
        let data = try ProcessOutput.readAll(from: out.fileHandleForReading)
        guard proc.terminationStatus == 0 else {
            throw DiskListerError.diskutilFailed("hdiutil attach failed")
        }
        let dict = try DiskPlistParser.parseDictionary(data)
        guard let entities = dict["system-entities"] as? [[String: Any]] else {
            throw DiskListerError.diskutilFailed("no system-entities")
        }
        var mountPoint: String?
        var device = ""
        for entity in entities {
            if let mp = entity["mount-point"] as? String, !mp.isEmpty {
                mountPoint = mp
            }
            if let dev = entity["dev-entry"] as? String {
                device = dev
            }
        }
        guard let mp = mountPoint else {
            throw DiskListerError.diskutilFailed("ISO attached but not mounted")
        }
        return Mounted(mountPoint: mp, device: device)
    }

    static func unmount(_ device: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        proc.arguments = ["detach", device, "-quiet"]
        try proc.run()
        proc.waitUntilExit()
    }
}

enum WimlibLocator {
    static func findBinary() -> String? {
        if let path = ProcessInfo.processInfo.environment["WIMLIB_IMAGEX"],
           FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        for candidate in WimlibSupport.candidateBinaries {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        proc.arguments = ["wimlib-imagex"]
        let out = Pipe()
        proc.standardOutput = out
        try? proc.run()
        proc.waitUntilExit()
        let data = (try? ProcessOutput.readAll(from: out.fileHandleForReading)) ?? Data()
        guard proc.terminationStatus == 0,
              let path = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return nil
        }
        return path
    }
}
#endif
