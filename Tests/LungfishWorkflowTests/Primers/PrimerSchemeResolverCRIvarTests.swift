import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// iVar 1.4.4 reads a primer BED whose lines end with a lone "\r" (Excel for Mac's text save) as one line. For a
/// BED6 it reports "Found 1 primers in BED file", trims only that primer and exits 0, so the other primers stay on
/// the reads with no words. The same scheme with "\n" or "\r\n" line ends trims every primer: lane PIV measured 197
/// of 197 reads primer-trimmed with LF and CRLF and 1 with CR (PRIMER-BED-CR-IVAR). So the BED that LGE stages for
/// iVar and Viral Recon must end its lines with "\n" wherever the scheme's BED ends them with a lone "\r".
final class PrimerSchemeResolverCRIvarTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeResolverCRIvarTests-\(UUID().uuidString)", isDirectory: true)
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

    private static func bed(_ lineEnd: String) -> String {
        primerLines.map { $0 + lineEnd }.joined()
    }

    /// The BAM names the scheme's own accession: the BED that iVar reads has "\n" line ends, and the bundle's
    /// own BED is left as it was.
    func testCanonicalAccessionStagesACROnlyBEDWithLFLineEnds() throws {
        let bundle = try makeBundle(bedText: Self.bed("\r"), name: "cr-canonical")
        let resolved = try resolve(bundle, target: "MN908947.3")
        XCTAssertEqual(try Data(contentsOf: resolved.bedURL), Data(Self.bed("\n").utf8),
                       "iVar reads a lone-CR BED as one primer, so the staged BED ends each line with LF")
        XCTAssertTrue(resolved.isRewritten, "the staged BED is a temp copy, not the bundle's own file")
        XCTAssertEqual(try Data(contentsOf: bundle.bedURL), Data(Self.bed("\r").utf8),
                       "the bundle's own BED is not changed")
    }

    /// The BAM names an equivalent accession: every line is renamed and ends with "\n".
    func testEquivalentAccessionStagesACROnlyBEDWithLFLineEnds() throws {
        let bundle = try makeBundle(bedText: Self.bed("\r"), name: "cr-equivalent")
        let resolved = try resolve(bundle, target: "NC_045512.2")
        let expected = Self.bed("\n").replacingOccurrences(of: "MN908947.3", with: "NC_045512.2")
        XCTAssertEqual(try Data(contentsOf: resolved.bedURL), Data(expected.utf8),
                       "iVar reads a lone-CR BED as one primer, so the staged BED ends each line with LF")
    }

    /// Viral Recon's staged `primers/primers.bed` (which its iVar reads) has "\n" line ends.
    func testViralReconStagesACROnlyBEDWithLFLineEnds() throws {
        let bundle = try makeBundle(bedText: Self.bed("\r"), name: "cr-viralrecon")
        let destination = tempDir.appendingPathComponent("run", isDirectory: true)
        let selection = try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: bundle.url,
            referenceName: "MN908947.3",
            destinationDirectory: destination
        )
        XCTAssertEqual(try Data(contentsOf: selection.bedURL), Data(Self.bed("\n").utf8),
                       "Viral Recon's iVar reads the staged BED, so it ends each line with LF")
    }

    /// Pin: iVar reads a CRLF BED in full (lane PIV), so a CRLF scheme on its own accession is used as it is.
    func testCanonicalAccessionUsesACRLFBEDAsItIs() throws {
        let bundle = try makeBundle(bedText: Self.bed("\r\n"), name: "crlf-canonical")
        let resolved = try resolve(bundle, target: "MN908947.3")
        XCTAssertFalse(resolved.isRewritten)
        XCTAssertEqual(resolved.bedURL, bundle.bedURL)
    }

    /// Pin: an LF scheme on its own accession is used as it is.
    func testCanonicalAccessionUsesAnLFBEDAsItIs() throws {
        let bundle = try makeBundle(bedText: Self.bed("\n"), name: "lf-canonical")
        let resolved = try resolve(bundle, target: "MN908947.3")
        XCTAssertFalse(resolved.isRewritten)
        XCTAssertEqual(resolved.bedURL, bundle.bedURL)
    }

    // MARK: - Helpers

    private func resolve(_ bundle: PrimerSchemeBundle, target: String) throws -> PrimerSchemeResolver.Resolved {
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: target)
        if resolved.isRewritten {
            addTeardownBlock { try? FileManager.default.removeItem(at: resolved.bedURL) }
        }
        return resolved
    }

    private func makeBundle(bedText: String, name: String) throws -> PrimerSchemeBundle {
        let bundleURL = tempDir.appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = """
            {
              "schema_version": 1,
              "name": "\(name)",
              "display_name": "CR iVar probe",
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
        try Data("# CR iVar probe\n".utf8).write(to: bundleURL.appendingPathComponent("PROVENANCE.md"))
        return try PrimerSchemeBundle.load(from: bundleURL)
    }
}
