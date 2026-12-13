import XCTest
import LungfishWorkflow
@testable import LungfishCLI

final class BAMCoverageRegionsTests: XCTestCase {
    func testSavingAfterPreviewRequiresAValidSourceDigest() throws {
        let fixed = ["--bundle", "/test.lungfishref", "--alignment-track", "reads", "--low", "3", "--register"]
        XCTAssertThrowsError(try BAMCoverageRegions.parse(fixed + ["--source-digest", "changed"]))
        let digest = String(repeating: "2", count: 64)
        let command = try BAMCoverageRegions.parse(fixed + ["--source-digest", digest])
        XCTAssertEqual(command.sourceDigest, digest)
        XCTAssertThrowsError(try command.checkSource(String(repeating: "a", count: 64)))
        XCTAssertNoThrow(try command.checkSource(digest))
    }

    func testCoverageScopeAndValidation() throws {
        let fixed = ["--bundle", "/example.lungfishref", "--alignment-track", "reads", "--output", "/result"]
        let args = fixed + ["--low", "3", "--high", "9", "--separate-zero", "--reference", "r", "--start", "2", "--end", "8"]
        let command = try BAMCoverageRegions.parse(args)
        XCTAssertEqual(try command.settings().scope, "r:2-8")
        XCTAssertEqual(try command.criteria().low, 3)
        XCTAssertTrue(try command.criteria().separateZero)
        XCTAssertEqual(try CoverageRegionWorkflow.spans(header: "@SQ\tSN:r\tLN:8\n", name: "r", start: 2, end: 8).first?.range, 1..<8)
        XCTAssertThrowsError(try BAMCoverageRegions.parse(fixed + ["--low", "10", "--high", "9"]))
        XCTAssertThrowsError(try BAMCoverageRegions.parse(fixed + ["--low", "1", "--start", "1"]))
        XCTAssertThrowsError(try BAMCoverageRegions.parse(fixed + ["--low", "1", "--reference", "r", "--start", "0", "--end", "4"]))
        XCTAssertThrowsError(try BAMCoverageRegions.parse(fixed + ["--low", "1", "--reference", " "]))
        XCTAssertThrowsError(try CoverageRegionWorkflow.spans(header: "@SQ\tSN:r\tLN:8", name: "r", start: 1, end: 9))
        XCTAssertEqual(try CoverageRegionWorkflow.spans(
            header: "@SQ\tLN:100\tSN:first\n@SQ\tSN:uncovered\tLN:8", name: nil, start: nil, end: nil
        ).map(\.name), ["first", "uncovered"])
    }
}
