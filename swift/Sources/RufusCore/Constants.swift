import Foundation

/// Shared constants for the macos-rufus Swift flash engine.
///
/// Keep these aligned with `rufus.py` / `rufus_worker.py`, except where we
/// intentionally fix known upstream bugs (documented inline).
public enum RufusConstants {
    /// Maximum single-file size on FAT32: 4 GiB − 1 byte (`2^32 − 1`).
    ///
    /// Upstream `rufus.py` sets `FAT32_LIMIT = 4 * 1024**3` (exactly 4 GiB) and
    /// splits when `size > FAT32_LIMIT`. A file of exactly 4 GiB would therefore
    /// skip the split path and then fail to land on FAT32. We use the real
    /// filesystem limit so any file larger than 4 GiB − 1 is split / rejected.
    public static let fat32MaxFileSize: UInt64 = (4 * 1024 * 1024 * 1024) - 1

    /// Chunk size for raw (`dd`-style) writes to `/dev/rdiskN`. Must be a
    /// multiple of 512 — matches `_DD_CHUNK` in `rufus.py`.
    public static let ddChunkSize: Int = 4 * 1024 * 1024

    /// `wimlib-imagex split` part size in MiB (FAT32-safe). Matches `_WIM_PART_MB`.
    public static let wimPartSizeMB: Int = 3800

    /// `WIMLIB_ERR_UNSUPPORTED` — solid / LZMS WIMs cannot be split directly.
    public static let wimlibErrorUnsupported: Int32 = 68

    /// Default volume label for Windows FAT32 USBs.
    public static let windowsVolumeLabel = "WINUSB"

    /// Progress stages emitted by the privileged worker (mirrors `rufus_worker.py`).
    public enum Stage: String, Codable, Sendable, CaseIterable {
        case mount
        case format
        case bootsectors
        case copyFiles = "copy_files"
        case copyWim = "copy_wim"
        case write
        case verify
        case eject
        case complete
        case error
    }
}
