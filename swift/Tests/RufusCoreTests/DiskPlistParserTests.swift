import XCTest
@testable import RufusCore

final class DiskPlistParserTests: XCTestCase {
    func testWholeDisksFromList() throws {
        let data = try fixture("diskutil_list_external.xml")
        let disks = try DiskPlistParser.wholeDisks(fromListPlist: data)
        XCTAssertEqual(disks, ["disk4", "disk5"])
    }

    func testUSBIdentity() throws {
        let data = try fixture("diskutil_info_usb.xml")
        let disk = try DiskPlistParser.diskIdentity(fromInfoPlist: data)
        XCTAssertEqual(disk.bsdName, "disk4")
        XCTAssertEqual(disk.deviceNode, "/dev/disk4")
        XCTAssertEqual(disk.mediaName, "SanDisk Ultra")
        XCTAssertEqual(disk.totalSize, 15_854_469_120)
        XCTAssertEqual(disk.busProtocol, "USB")
        XCTAssertEqual(disk.diskUUID, "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")
        XCTAssertFalse(disk.isInternal)
        XCTAssertTrue(disk.isRemovable)
        XCTAssertTrue(disk.isWholeDisk)
        XCTAssertTrue(disk.isPhysical)
        XCTAssertEqual(disk.rawDeviceNode, "/dev/rdisk4")
    }

    func testInternalIdentity() throws {
        let disk = try DiskPlistParser.diskIdentity(fromInfoPlist: fixture("diskutil_info_internal.xml"))
        XCTAssertTrue(disk.isInternal)
        XCTAssertFalse(disk.isRemovable)
        XCTAssertEqual(disk.bsdName, "disk0")
    }

    func testBootWholeDiskFromRootInfo() throws {
        let bsd = try DiskPlistParser.bootWholeDiskBSDName(fromRootInfoPlist: fixture("diskutil_info_root.xml"))
        XCTAssertEqual(bsd, "disk3")
    }

    func testHdiutilMountPoint() throws {
        let mp = try DiskPlistParser.mountPoint(fromHdiutilAttachPlist: fixture("hdiutil_attach.xml"))
        XCTAssertEqual(mp, "/Volumes/Win11_ISO")
    }

    private func fixture(_ name: String) throws -> Data {
        try FixtureSupport.data(named: name)
    }
}
