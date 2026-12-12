import Foundation

/// Parses `diskutil` / `hdiutil` XML or binary property lists without calling
/// those tools — tests feed fixtures; the macOS app/helper supplies live output.
public enum DiskPlistParser {
    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case invalidPlist
        case missingKey(String)
        case unexpectedType(String)

        public var description: String {
            switch self {
            case .invalidPlist: return "Invalid property list"
            case .missingKey(let k): return "Missing plist key: \(k)"
            case .unexpectedType(let k): return "Unexpected type for key: \(k)"
            }
        }
    }

    /// Parse raw plist bytes into a property-list object graph.
    public static func parseObject(_ data: Data) throws -> Any {
        var format = PropertyListSerialization.PropertyListFormat.xml
        do {
            return try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        } catch {
            throw ParseError.invalidPlist
        }
    }

    public static func parseDictionary(_ data: Data) throws -> [String: Any] {
        let obj = try parseObject(data)
        guard let dict = obj as? [String: Any] else {
            throw ParseError.unexpectedType("root")
        }
        return dict
    }

    /// `diskutil list -plist external physical` → whole-disk BSD names.
    public static func wholeDisks(fromListPlist data: Data) throws -> [String] {
        let dict = try parseDictionary(data)
        guard let disks = dict["WholeDisks"] as? [String] else {
            throw ParseError.missingKey("WholeDisks")
        }
        return disks
    }

    /// `diskutil info -plist diskN` → `DiskIdentity`.
    public static func diskIdentity(fromInfoPlist data: Data) throws -> DiskIdentity {
        let info = try parseDictionary(data)

        let bsdName: String
        if let id = info["DeviceIdentifier"] as? String {
            bsdName = id
        } else if let node = info["DeviceNode"] as? String {
            bsdName = node.replacingOccurrences(of: "/dev/", with: "")
        } else {
            throw ParseError.missingKey("DeviceIdentifier")
        }

        let deviceNode: String
        if let node = info["DeviceNode"] as? String {
            deviceNode = node
        } else {
            deviceNode = "/dev/\(bsdName)"
        }

        let mediaName = (info["MediaName"] as? String)
            ?? (info["IORegistryEntryName"] as? String)
            ?? "Unknown"

        let totalSize: UInt64
        if let n = info["TotalSize"] as? Int {
            totalSize = UInt64(n)
        } else if let n = info["TotalSize"] as? Int64 {
            totalSize = UInt64(n)
        } else if let n = info["TotalSize"] as? UInt64 {
            totalSize = n
        } else {
            throw ParseError.missingKey("TotalSize")
        }

        let busProtocol = (info["BusProtocol"] as? String) ?? "?"
        let diskUUID = info["DiskUUID"] as? String
        let isInternal = boolish(info["Internal"]) ?? false
        let isRemovable = boolish(info["Removable"])
            ?? boolish(info["RemovableMedia"])
            ?? boolish(info["RemovableMediaOrExternalDevice"])
            ?? false
        let isWholeDisk = boolish(info["WholeDisk"]) ?? !bsdName.contains("s")
        // Physical vs virtual: APFS/synthesized disks often set VirtualOrPhysical == "Virtual"
        let virtualOrPhysical = info["VirtualOrPhysical"] as? String
        let isPhysical = (virtualOrPhysical?.caseInsensitiveCompare("Virtual") != .orderedSame)

        return DiskIdentity(
            bsdName: bsdName,
            deviceNode: deviceNode,
            mediaName: mediaName,
            totalSize: totalSize,
            busProtocol: busProtocol,
            diskUUID: diskUUID,
            isInternal: isInternal,
            isRemovable: isRemovable,
            isWholeDisk: isWholeDisk,
            isPhysical: isPhysical
        )
    }

    /// `hdiutil attach -plist …` → first mount point path, if any.
    public static func mountPoint(fromHdiutilAttachPlist data: Data) throws -> String? {
        let dict = try parseDictionary(data)
        guard let entities = dict["system-entities"] as? [[String: Any]] else {
            return nil
        }
        for entity in entities {
            if let mp = entity["mount-point"] as? String, !mp.isEmpty {
                return mp
            }
        }
        return nil
    }

    /// Boot disk BSD name from `diskutil info -plist /` (uses `ParentWholeDisk` or `DeviceIdentifier`).
    public static func bootWholeDiskBSDName(fromRootInfoPlist data: Data) throws -> String {
        let info = try parseDictionary(data)
        if let parent = info["ParentWholeDisk"] as? String, !parent.isEmpty {
            return parent
        }
        if let whole = boolish(info["WholeDisk"]), whole,
           let id = info["DeviceIdentifier"] as? String {
            return id
        }
        if let id = info["DeviceIdentifier"] as? String {
            // e.g. disk3s1s1 → disk3
            let parts = id.split(separator: "s", maxSplits: 1, omittingEmptySubsequences: false)
            if let first = parts.first {
                return String(first)
            }
        }
        throw ParseError.missingKey("ParentWholeDisk")
    }

    private static func boolish(_ value: Any?) -> Bool? {
        switch value {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        case let i as Int: return i != 0
        case let s as String:
            switch s.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        default: return nil
        }
    }
}
