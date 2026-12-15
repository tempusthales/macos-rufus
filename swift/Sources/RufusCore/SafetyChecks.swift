import Foundation

/// Disk safety policy enforced by the privileged helper (and previewed in the UI).
///
/// Upstream `rufus_worker.py` takes `disk_node` from JSON and runs as root with
/// no re-check. We deliberately do the opposite: the helper rebuilds identity
/// from live `diskutil` output and compares it to the request.
public enum SafetyChecks {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notWholeDisk
        case notPhysical
        case isInternal
        case isBootDisk
        case identityMismatch(String)
        case diskTooSmall(image: UInt64, disk: UInt64)
        case emptyImage
        case notExternalCandidate

        public var description: String {
            switch self {
            case .notWholeDisk:
                return "Target must be a whole disk (not a partition)."
            case .notPhysical:
                return "Target must be a physical disk (not a virtual/synthesized volume)."
            case .isInternal:
                return "Refusing to write to an internal disk."
            case .isBootDisk:
                return "Refusing to write to the boot disk."
            case .identityMismatch(let detail):
                return "Disk identity mismatch: \(detail). The selected drive may have changed."
            case .diskTooSmall(let image, let disk):
                return "Image (\(ByteFormatting.format(image))) is larger than the drive (\(ByteFormatting.format(disk)))."
            case .emptyImage:
                return "Image size must be greater than zero."
            case .notExternalCandidate:
                return "Target does not look like an external physical disk."
            }
        }
    }

    /// Validate a live disk identity against the request the user confirmed.
    ///
    /// - Parameters:
    ///   - claimed: Identity captured in the UI when the user picked the disk.
    ///   - live: Identity freshly read by the helper from `diskutil info`.
    ///   - bootBSDName: Whole-disk BSD name that currently holds `/`.
    ///   - imageSize: Image byte size — Windows and Linux paths both checked
    ///     (upstream Windows CLI never checked this).
    ///   - listedExternalPhysical: When non-nil, `live.bsdName` must appear in
    ///     this `diskutil list external physical` result.
    public static func validateTarget(
        claimed: DiskIdentity,
        live: DiskIdentity,
        bootBSDName: String,
        imageSize: UInt64,
        listedExternalPhysical: [String]? = nil
    ) -> Result<Void, Failure> {
        if imageSize == 0 {
            return .failure(.emptyImage)
        }
        if !live.isWholeDisk {
            return .failure(.notWholeDisk)
        }
        if !live.isPhysical {
            return .failure(.notPhysical)
        }
        if live.isInternal {
            return .failure(.isInternal)
        }
        if live.bsdName == bootBSDName || live.deviceNode.hasSuffix(bootBSDName) {
            return .failure(.isBootDisk)
        }
        if let listed = listedExternalPhysical, !listed.contains(live.bsdName) {
            return .failure(.notExternalCandidate)
        }

        if let mismatch = identityMismatch(claimed: claimed, live: live) {
            return .failure(.identityMismatch(mismatch))
        }

        if imageSize > live.totalSize {
            return .failure(.diskTooSmall(image: imageSize, disk: live.totalSize))
        }

        return .success(())
    }

    /// Compare claimed vs live identity using more than the BSD node name.
    public static func identityMismatch(claimed: DiskIdentity, live: DiskIdentity) -> String? {
        if claimed.bsdName != live.bsdName {
            return "BSD name \(claimed.bsdName) ≠ \(live.bsdName)"
        }
        if claimed.deviceNode != live.deviceNode {
            return "device node \(claimed.deviceNode) ≠ \(live.deviceNode)"
        }
        if claimed.totalSize != live.totalSize {
            return "size \(claimed.totalSize) ≠ \(live.totalSize)"
        }
        if claimed.mediaName != live.mediaName {
            return "media name \(claimed.mediaName) ≠ \(live.mediaName)"
        }
        if let claimedUUID = claimed.diskUUID, let liveUUID = live.diskUUID,
           claimedUUID != liveUUID {
            return "DiskUUID \(claimedUUID) ≠ \(liveUUID)"
        }
        // If the UI had a UUID and live lost it (or vice versa), still require
        // the other fields above — do not treat missing UUID alone as a match failure.
        return nil
    }

    /// UI policy: large disks and non-removable external disks need a typed confirm.
    public static func confirmationPolicy(
        for disk: DiskIdentity,
        largeDiskThreshold: UInt64 = 64 * 1024 * 1024 * 1024
    ) -> ConfirmationPolicy {
        var reasons: [String] = []
        if !disk.isRemovable {
            reasons.append(
                "This disk is external but not marked removable (often a Thunderbolt/USB enclosure or HDD)."
            )
        }
        if disk.totalSize >= largeDiskThreshold {
            reasons.append(
                "This disk is \(ByteFormatting.format(disk.totalSize)) — larger than a typical installer stick."
            )
        }
        return ConfirmationPolicy(
            requiresStrongConfirmation: !reasons.isEmpty,
            reasons: reasons
        )
    }
}
