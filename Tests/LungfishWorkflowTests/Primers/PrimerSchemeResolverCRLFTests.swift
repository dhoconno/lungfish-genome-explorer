import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// When a BAM names the scheme's equivalent accession, the resolver rewrites column 1 of every primer line, and
/// `ivar trim` then reads that BED. A primer line left with the canonical name names nothing in the BAM, so iVar
/// trims none of those primers and says nothing. A BED saved on Windows ends its lines with "\r\n" (one Character
/// in Swift, which "\n" does not match), and Excel for Mac's text save ends them with a lone "\r"
/// (PRIMER-REWRITE-CRLF-FIRST-LINE).
final class PrimerSchemeResolverCRLFTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeResolverCRLFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private static let primerLines = [
        "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+",
        "MN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-",
        "MN908947.3\t320\t342\tnCoV-2019_2_LEFT\t2\t+",
        "MN908947.3\t704\t726\tnCoV-2019_2_RIGHT\t2\t-",
    ]

    /// Every line of a CRLF BED gets the equivalent accession, and each keeps its own "\r\n".
    func testEquivalentAccessionRewritesEveryLineOfACRLFBED() throws {
        try assertRewritesEveryLine(lineEnd: "\r\n", name: "crlf")
    }

    /// Every line of a BED with lone "\r" line ends gets the equivalent accession, and each ends with "\n", because
    /// iVar reads a lone-CR BED as one primer (PRIMER-BED-CR-IVAR).
    func testEquivalentAccessionRewritesEveryLineOfACROnlyBED() throws {
        try assertRewritesEveryLine(lineEnd: "\r", name: "cr", stagedLineEnd: "\n")
    }

    /// An LF BED whose last line has no line end keeps that shape, and a comment line passes through unchanged.
    func testEquivalentAccessionKeepsAnLFBEDWithoutAFinalLineEnd() throws {
        let text = "# primers\n" + Self.primerLines.joined(separator: "\n")
        let resolved = try resolveEquivalent(bedText: text, name: "lf")
        let expected = text.replacingOccurrences(of: "MN908947.3", with: "NC_045512.2")
        XCTAssertEqual(try String(contentsOf: resolved, encoding: .utf8), expected)
    }

    // MARK: - Helpers

    private func assertRewritesEveryLine(
        lineEnd: String, name: String, stagedLineEnd: String? = nil, line: UInt = #line
    ) throws {
        let text = Self.primerLines.map { $0 + lineEnd }.joined()
        let stagedText = Self.primerLines.map { $0 + (stagedLineEnd ?? lineEnd) }.joined()
        let resolved = try resolveEquivalent(bedText: text, name: name)
        let rewritten = try Data(contentsOf: resolved)
        let columnOne = String(decoding: rewritten, as: UTF8.self)
            .split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .map { $0.split(separator: "\t").first.map(String.init) ?? "" }
        XCTAssertEqual(columnOne, Array(repeating: "NC_045512.2", count: 4),
                       "every primer line names the BAM's accession, so iVar trims each primer", line: line)
        let expected = stagedText.replacingOccurrences(of: "MN908947.3", with: "NC_045512.2")
        XCTAssertEqual(rewritten, Data(expected.utf8), "only column 1 and a lone-CR line end change", line: line)
    }

    private func resolveEquivalent(bedText: String, name: String) throws -> URL {
        let bundleURL = tempDir.appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = """
            {
              "schema_version": 1,
              "name": "\(name)",
              "display_name": "CRLF probe",
              "reference_accessions": [
                { "accession": "MN908947.3", "canonical": true },
                { "accession": "NC_045512.2", "equivalent": true }
              ],
              "primer_count": 4,
              "amplicon_count": 2
            }
            """
        try Data(manifest.utf8).write(to: bundleURL.appendingPathComponent("manifest.json"))
        try Data(bedText.utf8).write(to: bundleURL.appendingPathComponent("primers.bed"))
        try Data("# CRLF probe\n".utf8).write(to: bundleURL.appendingPathComponent("PROVENANCE.md"))
        let bundle = try PrimerSchemeBundle.load(from: bundleURL)

        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "NC_045512.2")
        XCTAssertTrue(resolved.isRewritten)
        addTeardownBlock { try? FileManager.default.removeItem(at: resolved.bedURL) }
        return resolved.bedURL
    }
}
