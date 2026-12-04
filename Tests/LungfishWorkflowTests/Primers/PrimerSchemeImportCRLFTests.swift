import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// A primer BED saved on Windows ends its lines with "\r\n", and Excel for Mac's text save ends them with a lone "\r".
/// Swift reads "\r\n" as one Character that "\n" does not match, so a reader that splits on "\n" sees one line
/// (PRIMER-IMPORT-CRLF-COUNT).
final class PrimerSchemeImportCRLFTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeImportCRLFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private static let primerLines = [
        "MN908947.3\t27\t51\tPanel_1_LEFT\t1\t+",
        "MN908947.3\t254\t276\tPanel_1_RIGHT\t1\t-",
        "MN908947.3\t404\t426\tPanel_2_LEFT\t2\t+",
        "MN908947.3\t612\t634\tPanel_2_RIGHT\t2\t-",
    ]

    // MARK: - PRIMER-IMPORT-CRLF-COUNT

    /// The imported scheme's manifest records every primer and amplicon of a CRLF BED.
    func testImportOfACRLFPrimerBEDRecordsEveryPrimerAndAmplicon() throws {
        let manifest = try importedManifest(lineEnd: "\r\n", name: "crlf")
        XCTAssertEqual(manifest.primerCount, 4, "a CRLF BED records each of its four primers")
        XCTAssertEqual(manifest.ampliconCount, 2, "a CRLF BED records both of its amplicons")
    }

    /// The imported scheme's manifest records every primer and amplicon of a BED with lone "\r" line ends.
    func testImportOfACROnlyPrimerBEDRecordsEveryPrimerAndAmplicon() throws {
        let manifest = try importedManifest(lineEnd: "\r", name: "cr")
        XCTAssertEqual(manifest.primerCount, 4, "a CR-only BED records each of its four primers")
        XCTAssertEqual(manifest.ampliconCount, 2, "a CR-only BED records both of its amplicons")
    }

    /// The Import Center's preview counts read the same lines.
    func testParseCountsReadsEveryLineOfACRLFPrimerBED() throws {
        let bedURL = try writeBED(lineEnd: "\r\n", name: "preview")
        let counts = try PrimerSchemeImportService.parseCounts(bedURL: bedURL)
        XCTAssertEqual(counts.primerCount, 4)
        XCTAssertEqual(counts.ampliconCount, 2)
    }

    // MARK: - Helpers

    private func writeBED(lineEnd: String, name: String) throws -> URL {
        let url = tempDir.appendingPathComponent("\(name).bed")
        let text = Self.primerLines.map { $0 + lineEnd }.joined()
        try Data(text.utf8).write(to: url)
        return url
    }

    private func importedManifest(lineEnd: String, name: String) throws -> PrimerSchemeManifest {
        let bedURL = try writeBED(lineEnd: lineEnd, name: name)
        let projectURL = tempDir.appendingPathComponent("\(name).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let result = try PrimerSchemeImportService.importBundle(
            request: PrimerSchemeImportRequest(
                bedURL: bedURL,
                fastaURL: nil,
                attachments: [],
                outputURL: URL(fileURLWithPath: "\(name)-panel.lungfishprimers"),
                projectURL: projectURL,
                displayName: "Panel",
                canonicalAccession: "MN908947.3",
                equivalentAccessions: [],
                argv: ["lungfish", "primers", "import", "--bed", bedURL.path],
                workflowName: "lungfish primers import",
                toolVersion: "test"
            )
        )
        return try PrimerSchemeBundle.load(from: result.bundleURL).manifest
    }
}
