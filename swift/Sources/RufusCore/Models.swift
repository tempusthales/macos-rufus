import Foundation

/// Kind of image detected by probing local file contents / ISO layout.
public enum ImageKind: String, Codable, Sendable, Equatable {
    case windows
    case linux
    case unknown
}

/// How a Linux (or raw) image should be written.
public enum LinuxWriteMode: String, Codable, Sendable, Equatable {
    /// Raw write to the whole disk (`dd` / rdisk), like upstream hybrid mode.
    case dd
    /// Format FAT32 and copy files (UEFI-only).
    case copy
}

public enum PartitionScheme: String, Codable, Sendable, Equatable {
    case mbr = "MBR"
    case gpt = "GPT"
}

/// Result of probing a local `.iso` / `.img` without mounting (where possible).
public struct ImageProbe: Codable, Sendable, Equatable {
    public var kind: ImageKind
    public var hybrid: Bool
    public var uefi: Bool
    /// True for raw `.img` disk images (always written in `dd` mode).
    public var raw: Bool
    public var label: String
    public var size: UInt64
    public var path: String

    public init(
        kind: ImageKind,
        hybrid: Bool,
        uefi: Bool,
        raw: Bool = false,
        label: String,
        size: UInt64,
        path: String
    ) {
        self.kind = kind
        self.hybrid = hybrid
        self.uefi = uefi
        self.raw = raw
        self.label = label
        self.size = size
        self.path = path
    }
}

/// Boot capabilities detected from a mounted Windows ISO tree.
public struct WindowsISOInfo: Codable, Sendable, Equatable {
    public var uefi: Bool
    public var hasBootsect: Bool
    public var isWin7Era: Bool

    public init(uefi: Bool, hasBootsect: Bool, isWin7Era: Bool) {
        self.uefi = uefi
        self.hasBootsect = hasBootsect
        self.isWin7Era = isWin7Era
    }
}

/// Stable identity for a whole disk. The helper re-validates these fields and
/// must never trust a BSD node name alone (upstream worker bug).
public struct DiskIdentity: Codable, Sendable, Equatable, Hashable {
    /// BSD name without `/dev/`, e.g. `disk4`.
    public var bsdName: String
    /// Full device node, e.g. `/dev/disk4`.
    public var deviceNode: String
    public var mediaName: String
    public var totalSize: UInt64
    public var busProtocol: String
    /// `diskutil` `DiskUUID` when present — preferred match key.
    public var diskUUID: String?
    public var isInternal: Bool
    public var isRemovable: Bool
    public var isWholeDisk: Bool
    public var isPhysical: Bool

    public init(
        bsdName: String,
        deviceNode: String,
        mediaName: String,
        totalSize: UInt64,
        busProtocol: String,
        diskUUID: String? = nil,
        isInternal: Bool,
        isRemovable: Bool,
        isWholeDisk: Bool = true,
        isPhysical: Bool = true
    ) {
        self.bsdName = bsdName
        self.deviceNode = deviceNode
        self.mediaName = mediaName
        self.totalSize = totalSize
        self.busProtocol = busProtocol
        self.diskUUID = diskUUID
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isWholeDisk = isWholeDisk
        self.isPhysical = isPhysical
    }

    /// Raw character device used for sector I/O (`/dev/rdiskN`).
    public var rawDeviceNode: String {
        if deviceNode.hasPrefix("/dev/disk") {
            return deviceNode.replacingOccurrences(of: "/dev/disk", with: "/dev/rdisk")
        }
        if bsdName.hasPrefix("disk") {
            return "/dev/r" + bsdName
        }
        return deviceNode
    }
}

/// Linux / raw write options chosen in the UI (mirrors worker `linux` JSON).
public struct LinuxWriteOptions: Codable, Sendable, Equatable {
    public var mode: LinuxWriteMode
    public var scheme: PartitionScheme
    public var label: String
    public var verify: Bool

    public init(
        mode: LinuxWriteMode,
        scheme: PartitionScheme = .mbr,
        label: String = "LINUXUSB",
        verify: Bool = false
    ) {
        self.mode = mode
        self.scheme = scheme
        self.label = label
        self.verify = verify
    }
}

/// Fully validated flash request sent from the app to the helper over XPC.
public struct FlashRequest: Codable, Sendable, Equatable {
    public var imagePath: String
    /// The disk the user picked — helper must re-identify and re-validate.
    public var disk: DiskIdentity
    public var linux: LinuxWriteOptions?
    /// Expected image size (bytes). Helper checks the disk is large enough.
    public var imageSize: UInt64
    /// When true, Windows path will split oversized WIMs with wimlib.
    public var wimlibAvailable: Bool

    public init(
        imagePath: String,
        disk: DiskIdentity,
        linux: LinuxWriteOptions? = nil,
        imageSize: UInt64,
        wimlibAvailable: Bool = false
    ) {
        self.imagePath = imagePath
        self.disk = disk
        self.linux = linux
        self.imageSize = imageSize
        self.wimlibAvailable = wimlibAvailable
    }
}

/// High-level write plan produced before any privileged work starts.
public enum WritePlan: Codable, Sendable, Equatable {
    case windowsFAT32MBR(needsWimSplit: Bool, wimSize: UInt64?)
    case linuxDD(verify: Bool)
    case linuxFileCopy(scheme: PartitionScheme, label: String)

    public var requiresWimlib: Bool {
        if case let .windowsFAT32MBR(needsWimSplit, _) = self {
            return needsWimSplit
        }
        return false
    }
}

/// Whether the UI should demand an extra confirmation before flashing.
public struct ConfirmationPolicy: Sendable, Equatable {
    public var requiresStrongConfirmation: Bool
    public var reasons: [String]

    public init(requiresStrongConfirmation: Bool, reasons: [String]) {
        self.requiresStrongConfirmation = requiresStrongConfirmation
        self.reasons = reasons
    }
}
