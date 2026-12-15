import XCTest
@testable import RufusCore

final class WritePlanTests: XCTestCase {
    func testWindowsPlanWithoutLargeWim() {
        let probe = ImageProbe(
            kind: .windows, hybrid: false, uefi: true,
            label: "WIN", size: 5_000_000_000, path: "/tmp/a.iso"
        )
        let plan = WritePlanBuilder.plan(
            probe: probe,
            linuxOptions: nil,
            windowsWimSize: 3_000_000_000,
            wimlibAvailable: false
        )
        XCTAssertEqual(plan, .success(.windowsFAT32MBR(needsWimSplit: false, wimSize: 3_000_000_000)))
    }

    func testWindowsPlanRequiresWimlibWhenOverFAT32Limit() {
        let probe = ImageProbe(
            kind: .windows, hybrid: false, uefi: true,
            label: "WIN", size: 6_000_000_000, path: "/tmp/a.iso"
        )
        let fourGiB: UInt64 = 4 * 1024 * 1024 * 1024
        let plan = WritePlanBuilder.plan(
            probe: probe,
            linuxOptions: nil,
            windowsWimSize: fourGiB,
            wimlibAvailable: false
        )
        guard case .failure(.wimlibRequired) = plan else {
            return XCTFail("expected wimlibRequired, got \(plan)")
        }
    }

    func testWindowsPlanSplitsWhenWimlibPresent() {
        let probe = ImageProbe(
            kind: .windows, hybrid: false, uefi: true,
            label: "WIN", size: 6_000_000_000, path: "/tmp/a.iso"
        )
        let plan = WritePlanBuilder.plan(
            probe: probe,
            linuxOptions: nil,
            windowsWimSize: 5_000_000_000,
            wimlibAvailable: true
        )
        XCTAssertEqual(plan, .success(.windowsFAT32MBR(needsWimSplit: true, wimSize: 5_000_000_000)))
        XCTAssertTrue(plan.value?.requiresWimlib ?? false)
    }

    func testLinuxDDPlan() {
        let probe = ImageProbe(
            kind: .linux, hybrid: true, uefi: true, raw: false,
            label: "Ubuntu", size: 2_000_000_000, path: "/tmp/u.iso"
        )
        let opts = LinuxWriteOptions(mode: .dd, verify: true)
        let plan = WritePlanBuilder.plan(probe: probe, linuxOptions: opts)
        XCTAssertEqual(plan, .success(.linuxDD(verify: true)))
    }

    func testLinuxCopyPlan() {
        let probe = ImageProbe(
            kind: .linux, hybrid: false, uefi: true,
            label: "Arch", size: 1_000_000_000, path: "/tmp/a.iso"
        )
        let opts = LinuxWriteOptions(mode: .copy, scheme: .gpt, label: "archiso")
        let plan = WritePlanBuilder.plan(probe: probe, linuxOptions: opts)
        XCTAssertEqual(plan, .success(.linuxFileCopy(scheme: .gpt, label: "ARCHISO")))
    }

    func testWimlibMessageMentionsBrew() {
        let msg = WimlibSupport.missingMessage(wimSize: 5_000_000_000)
        XCTAssertTrue(msg.contains("brew install wimlib"))
        XCTAssertTrue(msg.contains("FAT32"))
    }
}

private extension Result {
    var value: Success? {
        if case .success(let v) = self { return v }
        return nil
    }
}
