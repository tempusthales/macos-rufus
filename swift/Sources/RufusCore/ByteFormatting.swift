import Foundation

public enum ByteFormatting {
    /// Format a byte count the way upstream `fmt_size` does (1 decimal place).
    public static func format(_ bytes: UInt64) -> String {
        var value = Double(bytes)
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var index = 0
        while value >= 1024 && index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return String(format: "%.1f %@", value, units[index])
    }
}
