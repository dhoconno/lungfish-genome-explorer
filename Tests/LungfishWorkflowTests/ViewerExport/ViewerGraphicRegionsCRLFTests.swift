import Foundation
import XCTest
@testable import LungfishWorkflow

/// `bundle export-graphic --regions-file` draws one figure for each region line. A BED saved on Windows ends its lines
/// with "\r\n" (one Character in Swift, which "\n" does not match, so `hasSuffix("\r")` misses it too), and Excel for
/// Mac's text save ends them with a lone "\r" (VIEWER-REGIONS-CRLF).
final class ViewerGraphicRegionsCRLFTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ViewerGraphicRegionsCRLFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private static let named = [
        ViewerGraphicRegionsFile.Line(number: 1, contig: "chr1", start: 100, end: 200, name: "first"),
        ViewerGraphicRegionsFile.Line(number: 2, contig: "chr1", start: 999, end: 2000, name: "second"),
    ]

    /// A CRLF regions file with a name column gives both regions, each with its own name.
    func testACRLFRegionsFileWithNamesGivesEveryRegion() throws {
        let lines = try regions("chr1\t100\t200\tfirst\r\nchr1\t999\t2000\tsecond\r\n")
        XCTAssertEqual(lines, Self.named)
    }

    /// A regions file with lone "\r" line ends and a name column gives both regions.
    func testACROnlyRegionsFileWithNamesGivesEveryRegion() throws {
        let lines = try regions("chr1\t100\t200\tfirst\rchr1\t999\t2000\tsecond\r")
        XCTAssertEqual(lines, Self.named)
    }

    /// A CRLF BED3 regions file is read, not refused as having a start or an end that is not a whole number.
    func testACRLFBED3RegionsFileGivesEveryRegion() throws {
        let lines = try regions("chr1\t100\t200\r\nchr1\t999\t2000\r\n")
        XCTAssertEqual(lines.map(\.number), [1, 2])
        XCTAssertEqual(lines.map(\.end), [200, 2000])
        XCTAssertEqual(lines.map(\.name), [nil, nil])
    }

    /// In a CRLF file, a track line is skipped and a refusal names the bad line by its own number.
    func testACRLFRegionsFileRefusalNamesItsOwnLine() throws {
        XCTAssertThrowsError(try regions("track name=r\r\nchr1\t100\t200\tfirst\r\nchr1\t300\tx\r\n")) { error in
            XCTAssertEqual(
                (error as? ViewerGraphicRefusal)?.message,
                "Line 3 of regions.bed has a start or an end that is not a whole number. "
                    + "Give both as whole numbers, such as chr1, 999 and 2000."
            )
        }
    }

    private func regions(_ text: String) throws -> [ViewerGraphicRegionsFile.Line] {
        let url = temp.appendingPathComponent("regions.bed")
        try Data(text.utf8).write(to: url)
        return try ViewerGraphicRegionsFile.lines(of: url)
    }
}
