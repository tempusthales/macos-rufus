import Foundation
import XCTest

enum FixtureSupport {
    static func data(named name: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let candidates: [URL?] = [
            Bundle.module.resourceURL?.appendingPathComponent("Fixtures/\(name)"),
            Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"),
            Bundle.module.url(
                forResource: (name as NSString).deletingPathExtension,
                withExtension: (name as NSString).pathExtension,
                subdirectory: "Fixtures"
            ),
        ]
        for candidate in candidates {
            if let url = candidate, FileManager.default.fileExists(atPath: url.path) {
                return try Data(contentsOf: url)
            }
        }
        XCTFail("Missing fixture \(name)", file: file, line: line)
        throw NSError(domain: "FixtureSupport", code: 1)
    }
}
