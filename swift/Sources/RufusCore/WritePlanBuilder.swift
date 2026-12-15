import Foundation

/// Builds a flash plan from a probed image + user options, without touching disks.
public enum WritePlanBuilder {
    public enum Error: Swift.Error, Equatable, CustomStringConvertible {
        case unknownImage
        case linuxNotBootable
        case wimlibRequired(wimSize: UInt64)
        case fileTooLargeForFAT32(name: String, size: UInt64)

        public var description: String {
            switch self {
            case .unknownImage:
                return "Couldn't recognise this image as Windows or Linux."
            case .linuxNotBootable:
                return "This ISO isn't hybrid and has no UEFI boot files, so it can't be made bootable from macOS."
            case .wimlibRequired(let size):
                return WimlibSupport.missingMessage(wimSize: size)
            case .fileTooLargeForFAT32(let name, let size):
                return "\(name) (\(ByteFormatting.format(size))) exceeds \(FAT32.limitDescription) and can't be stored on FAT32."
            }
        }
    }

    /// Decide the write plan. For Windows, pass the install.wim/esd size when known.
    public static func plan(
        probe: ImageProbe,
        linuxOptions: LinuxWriteOptions?,
        windowsWimSize: UInt64? = nil,
        wimlibAvailable: Bool = false,
        oversizedNonWimFiles: [(name: String, size: UInt64)] = []
    ) -> Result<WritePlan, Error> {
        switch probe.kind {
        case .windows, .unknown:
            if let big = oversizedNonWimFiles.first {
                return .failure(.fileTooLargeForFAT32(name: big.name, size: big.size))
            }
            let wimSize = windowsWimSize
            let needsSplit = wimSize.map(FAT32.wimRequiresSplit) ?? false
            if needsSplit && !wimlibAvailable {
                return .failure(.wimlibRequired(wimSize: wimSize ?? 0))
            }
            return .success(.windowsFAT32MBR(needsWimSplit: needsSplit, wimSize: wimSize))

        case .linux:
            let opts = linuxOptions ?? defaultLinuxOptions(for: probe)
            switch opts.mode {
            case .dd:
                return .success(.linuxDD(verify: opts.verify))
            case .copy:
                if !probe.hybrid && !probe.uefi {
                    return .failure(.linuxNotBootable)
                }
                if let big = oversizedNonWimFiles.first {
                    return .failure(.fileTooLargeForFAT32(name: big.name, size: big.size))
                }
                return .success(.linuxFileCopy(scheme: opts.scheme, label: ImageValidation.fatLabel(opts.label)))
            }
        }
    }

    /// Default Linux options matching upstream interactive defaults.
    public static func defaultLinuxOptions(for probe: ImageProbe) -> LinuxWriteOptions {
        if probe.hybrid || probe.raw {
            return LinuxWriteOptions(mode: .dd, verify: false)
        }
        return LinuxWriteOptions(
            mode: .copy,
            scheme: .mbr,
            label: ImageValidation.fatLabel(probe.label),
            verify: false
        )
    }
}

/// Homebrew wimlib discovery messaging (helper/app resolve the binary on macOS).
public enum WimlibSupport {
    public static let brewInstallHint = "brew install wimlib"

    /// Paths the helper/app should search (Homebrew Intel + Apple Silicon).
    public static let candidateBinaries: [String] = [
        "/opt/homebrew/bin/wimlib-imagex",
        "/usr/local/bin/wimlib-imagex",
        "/opt/local/bin/wimlib-imagex",
    ]

    public static func missingMessage(wimSize: UInt64) -> String {
        let sizeText = wimSize > 0 ? " (\(ByteFormatting.format(wimSize)))" : ""
        return """
        install.wim\(sizeText) is larger than the FAT32 file limit (\(FAT32.limitDescription)). \
        Splitting it requires wimlib-imagex. Install with: \(brewInstallHint)
        """
    }

    public static func solidWimFallbackNote() -> String {
        """
        If wimlib-imagex split exits with code \(RufusConstants.wimlibErrorUnsupported) \
        (solid LZMS WIM, common on Windows 11 24H2+), the helper exports to a non-solid \
        LZX WIM first, then splits — same fallback as upstream `rufus.py`.
        """
    }
}
