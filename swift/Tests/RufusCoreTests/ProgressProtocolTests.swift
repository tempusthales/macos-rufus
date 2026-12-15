import XCTest
@testable import RufusCore

final class ProgressProtocolTests: XCTestCase {
    func testRoundTripLine() throws {
        let event = ProgressEvent(
            stage: .copyWim,
            status: "progress",
            percent: 42,
            phase: "Splitting",
            split: true
        )
        let line = try ProgressCodec.encodeLine(event)
        let decoded = try ProgressCodec.decodeLine(line)
        XCTAssertEqual(decoded, event)
        XCTAssertEqual(decoded.fractionComplete!, 0.42, accuracy: 0.0001)
    }

    func testJSONLStream() throws {
        let text = """
        {"stage":"mount","status":"start"}
        {"stage":"mount","status":"done","uefi":true}
        {"stage":"error","message":"boom"}
        """
        let events = try ProgressCodec.decodeLines(text)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[0].stage, .mount)
        XCTAssertEqual(events[1].uefi, true)
        XCTAssertEqual(events[2].message, "boom")
    }

    func testByteFormatting() {
        XCTAssertEqual(ByteFormatting.format(512), "512.0 B")
        XCTAssertEqual(ByteFormatting.format(1024), "1.0 KB")
        XCTAssertEqual(ByteFormatting.format(15_854_469_120), "14.8 GB")
    }
}
