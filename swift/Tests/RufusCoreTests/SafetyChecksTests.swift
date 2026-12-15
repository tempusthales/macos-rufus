import XCTest
@testable import RufusCore

final class SafetyChecksTests: XCTestCase {
    private var usb: DiskIdentity!
    private var internalDisk: DiskIdentity!
    private var largeExternal: DiskIdentity!

    override func setUpWithError() throws {
        usb = try DiskPlistParser.diskIdentity(fromInfoPlist: fixture("diskutil_info_usb.xml"))
        internalDisk = try DiskPlistParser.diskIdentity(fromInfoPlist: fixture("diskutil_info_internal.xml"))
        largeExternal = try DiskPlistParser.diskIdentity(fromInfoPlist: fixture("diskutil_info_large_external.xml"))
    }

    func testHappyPathExternalUSB() {
        let result = SafetyChecks.validateTarget(
            claimed: usb,
            live: usb,
            bootBSDName: "disk3",
            imageSize: 4_000_000_000,
            listedExternalPhysical: ["disk4", "disk5"]
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result)")
        }
    }

    func testRejectsInternal() {
        let result = SafetyChecks.validateTarget(
            claimed: internalDisk,
            live: internalDisk,
            bootBSDName: "disk3",
            imageSize: 100
        )
        guard case .failure(.isInternal) = result else {
            return XCTFail("expected isInternal, got \(result)")
        }
    }

    func testRejectsBootDisk() {
        var boot = usb!
        boot.bsdName = "disk3"
        boot.deviceNode = "/dev/disk3"
        let result = SafetyChecks.validateTarget(
            claimed: boot,
            live: boot,
            bootBSDName: "disk3",
            imageSize: 100,
            listedExternalPhysical: ["disk3"]
        )
        guard case .failure(.isBootDisk) = result else {
            return XCTFail("expected isBootDisk, got \(result)")
        }
    }

    func testRejectsIdentityMismatchEvenIfNodeMatches() {
        var live = usb!
        live.totalSize = usb.totalSize + 1
        let result = SafetyChecks.validateTarget(
            claimed: usb,
            live: live,
            bootBSDName: "disk3",
            imageSize: 100,
            listedExternalPhysical: ["disk4"]
        )
        guard case .failure(.identityMismatch) = result else {
            return XCTFail("expected identityMismatch, got \(result)")
        }
    }

    func testRejectsUUIDMismatch() {
        var live = usb!
        live.diskUUID = "00000000-0000-0000-0000-000000000000"
        let result = SafetyChecks.validateTarget(
            claimed: usb,
            live: live,
            bootBSDName: "disk3",
            imageSize: 100,
            listedExternalPhysical: ["disk4"]
        )
        guard case .failure(.identityMismatch) = result else {
            return XCTFail("expected identityMismatch, got \(result)")
        }
    }

    func testRejectsDiskTooSmall_WindowsPathWouldMissThisUpstream() {
        // Upstream Windows CLI never checks image vs disk size.
        let result = SafetyChecks.validateTarget(
            claimed: usb,
            live: usb,
            bootBSDName: "disk3",
            imageSize: usb.totalSize + 1,
            listedExternalPhysical: ["disk4"]
        )
        guard case .failure(.diskTooSmall(let image, let disk)) = result else {
            return XCTFail("expected diskTooSmall, got \(result)")
        }
        XCTAssertEqual(image, usb.totalSize + 1)
        XCTAssertEqual(disk, usb.totalSize)
    }

    func testRejectsNotInExternalPhysicalList() {
        let result = SafetyChecks.validateTarget(
            claimed: usb,
            live: usb,
            bootBSDName: "disk3",
            imageSize: 100,
            listedExternalPhysical: ["disk9"]
        )
        guard case .failure(.notExternalCandidate) = result else {
            return XCTFail("expected notExternalCandidate, got \(result)")
        }
    }

    func testStrongConfirmationForLargeNonRemovableExternal() {
        let policy = SafetyChecks.confirmationPolicy(for: largeExternal)
        XCTAssertTrue(policy.requiresStrongConfirmation)
        XCTAssertEqual(policy.reasons.count, 2)
    }

    func testNoStrongConfirmationForSmallRemovableUSB() {
        let policy = SafetyChecks.confirmationPolicy(for: usb)
        XCTAssertFalse(policy.requiresStrongConfirmation)
        XCTAssertTrue(policy.reasons.isEmpty)
    }

    private func fixture(_ name: String) throws -> Data {
        try FixtureSupport.data(named: name)
    }
}
