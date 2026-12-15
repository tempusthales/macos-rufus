import XCTest
@testable import RufusCore

final class ImageValidationTests: XCTestCase {
    func testExtensionValidation() {
        XCTAssertEqual(ImageValidation.validatedExtension(path: "/tmp/a.ISO"), .success("iso"))
        XCTAssertEqual(ImageValidation.validatedExtension(path: "/tmp/a.img"), .success("img"))
        guard case .failure(.unsupportedExtension) = ImageValidation.validatedExtension(path: "/tmp/a.dmg") else {
            return XCTFail("expected unsupportedExtension")
        }
    }

    func testHybridDetection() {
        var sector = Data(count: 512)
        sector[510] = 0x55
        sector[511] = 0xAA
        sector[0] = 0xEB // boot code
        XCTAssertTrue(ImageValidation.isHybridISO(sector512: sector))

        var empty = Data(count: 512)
        empty[510] = 0x55
        empty[511] = 0xAA
        XCTAssertFalse(ImageValidation.isHybridISO(sector512: empty))
    }

    func testRawImageProbe() {
        var data = Data(count: 1024)
        // MBR signature
        data[510] = 0x55
        data[511] = 0xAA
        // Partition entry at 446: type 0x0C, start LBA 2048, count 2048
        data[446 + 4] = 0x0C
        writeUInt32LE(&data, at: 446 + 8, value: 2048)
        writeUInt32LE(&data, at: 446 + 12, value: 2048)

        let size: UInt64 = 8 * 1024 * 1024
        let result = ImageValidation.probeRawImage(path: "/tmp/disk.img", data: data, size: size)
        guard case .success(let probe) = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(probe.kind, .linux)
        XCTAssertTrue(probe.raw)
        XCTAssertTrue(probe.hybrid)
        XCTAssertEqual(probe.size, size)
        XCTAssertEqual(probe.label, "disk")
    }

    func testClassifyWindowsISO() {
        let exists: (String) -> Bool = { path in
            ["bootmgr", "sources/install.wim", "efi/boot/bootx64.efi"].contains(path.lowercased())
        }
        let probe = ImageValidation.classifyMountedISO(
            path: "/Volumes/Win",
            size: 5_000_000_000,
            label: "WIN11",
            pathExists: exists,
            hybrid: false
        )
        XCTAssertEqual(probe.kind, .windows)
        XCTAssertTrue(probe.uefi)

        let info = ImageValidation.detectWindowsISO(pathExists: exists)
        XCTAssertTrue(info.uefi)
        XCTAssertFalse(info.isWin7Era)
    }

    func testClassifyLinuxISO() {
        let exists: (String) -> Bool = { ["casper", "boot/grub"].contains($0) }
        let probe = ImageValidation.classifyMountedISO(
            path: "/Volumes/Ubuntu",
            size: 2_000_000_000,
            label: "Ubuntu",
            pathExists: exists,
            hybrid: true
        )
        XCTAssertEqual(probe.kind, .linux)
        XCTAssertTrue(probe.hybrid)
    }

    func testFatLabel() {
        // Periods are not valid in FAT labels upstream (`[^A-Za-z0-9_ -]` → `_`).
        XCTAssertEqual(ImageValidation.fatLabel("Ubuntu 24.04 LTS!!!"), "UBUNTU 24_0")
        XCTAssertEqual(ImageValidation.fatLabel(""), "LINUXUSB")
    }

    private func writeUInt32LE(_ data: inout Data, at offset: Int, value: UInt32) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
}
