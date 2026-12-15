import Foundation

/// FAT32 file-size helpers.
///
/// See `RufusConstants.fat32MaxFileSize` for the intentional divergence from
/// upstream's exact-4-GiB `FAT32_LIMIT`.
public enum FAT32 {
    /// True when `size` cannot be stored as a single FAT32 file.
    public static func exceedsMaxFileSize(_ size: UInt64) -> Bool {
        size > RufusConstants.fat32MaxFileSize
    }

    /// True when a WIM of this size must be split (or rejected) for FAT32.
    public static func wimRequiresSplit(_ size: UInt64) -> Bool {
        exceedsMaxFileSize(size)
    }

    /// Human-facing explanation of the limit.
    public static var limitDescription: String {
        "FAT32 allows at most 4 GiB − 1 byte (4,294,967,295 bytes) per file"
    }
}
