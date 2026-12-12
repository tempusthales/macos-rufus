import Foundation

/// Local image probing (ISO / raw `.img`). No network downloads in this pass.
public enum ImageValidation {
    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case unsupportedExtension(String)
        case unreadable
        case notRawDiskImage
        case tooSmall

        public var description: String {
            switch self {
            case .unsupportedExtension(let ext):
                return "Unsupported image type '\(ext)'. Use a local .iso or .img file."
            case .unreadable:
                return "Could not read the image file."
            case .notRawDiskImage:
                return "Not a raw disk image with a valid MBR partition table."
            case .tooSmall:
                return "Image file is too small to be a disk image."
            }
        }
    }

    /// Validate extension and return a lowercase form (`.iso` / `.img`).
    public static func validatedExtension(path: String) -> Result<String, Error> {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "iso", "img":
            return .success(ext)
        default:
            return .failure(.unsupportedExtension(ext.isEmpty ? "(none)" : ext))
        }
    }

    /// Probe a raw `.img` from its first sectors (mirrors `probe_iso` for `.img`).
    public static func probeRawImage(path: String, data: Data, size: UInt64) -> Result<ImageProbe, Error> {
        guard size >= 512, data.count >= 512 else {
            return .failure(.tooSmall)
        }
        let sector = data.prefix(512)
        guard sector.count == 512,
              sector[sector.startIndex + 510] == 0x55,
              sector[sector.startIndex + 511] == 0xAA else {
            return .failure(.notRawDiskImage)
        }

        let gptSignature: Data
        if data.count >= 520 {
            gptSignature = data.subdata(in: 512..<520)
        } else {
            gptSignature = Data()
        }

        var validPartition = false
        var offset = 446
        while offset + 16 <= 510 {
            let entry = sector.subdata(in: sector.startIndex.advanced(by: offset)
                ..< sector.startIndex.advanced(by: offset + 16))
            let type = entry[entry.startIndex + 4]
            let startLBA = readUInt32LE(entry, at: 8)
            let count = readUInt32LE(entry, at: 12)
            if type != 0, startLBA != 0, count != 0 {
                let endBytes = UInt64(startLBA &+ count) &* 512
                if endBytes <= size {
                    if type != 0xEE || gptSignature == Data("EFI PART".utf8) {
                        validPartition = true
                        break
                    }
                }
            }
            offset += 16
        }

        guard validPartition else {
            return .failure(.notRawDiskImage)
        }

        let label = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return .success(
            ImageProbe(
                kind: .linux,
                hybrid: true,
                uefi: false,
                raw: true,
                label: label,
                size: size,
                path: path
            )
        )
    }

    /// True when the first sector looks like an isohybrid MBR (upstream `_is_hybrid_iso`).
    public static func isHybridISO(sector512: Data) -> Bool {
        guard sector512.count >= 512,
              sector512[sector512.startIndex + 510] == 0x55,
              sector512[sector512.startIndex + 511] == 0xAA else {
            return false
        }
        let code = sector512.subdata(in: 0..<446)
        let parts = sector512.subdata(in: 446..<510)
        let hasCode = code.contains { $0 != 0 }
        let hasParts = parts.contains { $0 != 0 }
        return hasCode || hasParts
    }

    /// Classify a mounted ISO directory tree (case-insensitive path checks).
    public static func classifyMountedISO(
        path: String,
        size: UInt64,
        label: String,
        pathExists: (String) -> Bool,
        hybrid: Bool
    ) -> ImageProbe {
        let windowsMarkers = ["bootmgr", "sources/install.wim", "sources/install.esd"]
        let isWindows = windowsMarkers.contains { pathExists($0) }
        let hasUEFI = pathExists("efi/boot/bootx64.efi")
        let linuxMarkers = [
            "casper", "live", "arch", "isolinux", "syslinux", "boot/grub",
            "loader/entries", "LiveOS", "boot/syslinux",
        ]
        let isLinux = !isWindows && linuxMarkers.contains { pathExists($0) }
        let kind: ImageKind = isWindows ? .windows : (isLinux ? .linux : .unknown)
        return ImageProbe(
            kind: kind,
            hybrid: hybrid,
            uefi: hasUEFI,
            raw: false,
            label: label,
            size: size,
            path: path
        )
    }

    /// Windows ISO boot analysis from a mount point (upstream `detect_iso`).
    public static func detectWindowsISO(pathExists: (String) -> Bool) -> WindowsISOInfo {
        let hasUEFI = pathExists("efi/boot/bootx64.efi")
        let hasBootsect = pathExists("boot/bootsect.dat")
        let hasBootmgr = pathExists("bootmgr")
        return WindowsISOInfo(
            uefi: hasUEFI,
            hasBootsect: hasBootsect,
            isWin7Era: hasBootmgr && !hasUEFI
        )
    }

    /// Sanitize a FAT volume label (max 11 chars) — upstream `_fat_label`.
    public static func fatLabel(_ label: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_ -"))
        let mapped = String(label.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let cleaned = mapped.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "LINUXUSB" : cleaned
        return String(base.prefix(11))
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let start = data.startIndex.advanced(by: offset)
        return UInt32(data[start])
            | UInt32(data[start + 1]) << 8
            | UInt32(data[start + 2]) << 16
            | UInt32(data[start + 3]) << 24
    }
}
