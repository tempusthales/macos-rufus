import XCTest
@testable import RufusCore

final class FAT32Tests: XCTestCase {
    func testMaxFileSizeIsFourGiBMinusOne() {
        XCTAssertEqual(RufusConstants.fat32MaxFileSize, 4_294_967_295)
        XCTAssertEqual(RufusConstants.fat32MaxFileSize, (4 * 1024 * 1024 * 1024) - 1)
    }

    func testExactlyFourGiBRequiresSplit() {
        // Upstream bug: FAT32_LIMIT == 4 GiB and split only when size > limit,
        // so a 4 GiB file would not be split yet cannot live on FAT32.
        let fourGiB: UInt64 = 4 * 1024 * 1024 * 1024
        XCTAssertTrue(FAT32.exceedsMaxFileSize(fourGiB))
        XCTAssertTrue(FAT32.wimRequiresSplit(fourGiB))
    }

    func testFourGiBMinusOneFits() {
        XCTAssertFalse(FAT32.exceedsMaxFileSize(RufusConstants.fat32MaxFileSize))
        XCTAssertFalse(FAT32.wimRequiresSplit(RufusConstants.fat32MaxFileSize))
    }

    func testSmallFileFits() {
        XCTAssertFalse(FAT32.exceedsMaxFileSize(100))
    }
}
