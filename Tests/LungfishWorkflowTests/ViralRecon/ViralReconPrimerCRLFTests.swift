import Foundation
import XCTest
@testable import LungfishWorkflow

/// A scheme without `primers.fasta` gets one cut from the reference, a record for each BED line, and its left and
/// right suffixes are read from the BED's names. A BED saved on Windows ends its lines with "\r\n" (one Character in
/// Swift, which "\n" does not match), and Excel for Mac's text save ends them with a lone "\r"
/// (VIRALRECON-PRIMER-FASTA-CRLF).
final class ViralReconPrimerCRLFTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = try ViralReconWorkflowTestFixtures.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private static let primerLines = [
        "MN908947.3\t4\t8\tamplicon_1_LEFT\t1\t+",
        "MN908947.3\t8\t12\tamplicon_1_RIGHT\t1\t-",
        "MN908947.3\t0\t4\tamplicon_2_LEFT\t2\t+",
        "MN908947.3\t12\t16\tamplicon_2_RIGHT\t2\t-",
    ]

    /// The derived primer FASTA holds one record for each primer of a CRLF BED, minus-strand ones reverse-complemented.
    func testDerivedPrimerFASTAHoldsEveryPrimerOfACRLFBED() throws {
        try assertDerivesEveryPrimer(lineEnd: "\r\n")
    }

    /// The derived primer FASTA holds one record for each primer of a BED with lone "\r" line ends.
    func testDerivedPrimerFASTAHoldsEveryPrimerOfACROnlyBED() throws {
        try assertDerivesEveryPrimer(lineEnd: "\r")
    }

    /// The suffixes come from every name of a CRLF BED, so `_F` and `_R` are found.
    func testSuffixesAreReadFromEveryNameOfACRLFBED() throws {
        let staged = try stage(lines: ["MN908947.3\t0\t4\tp1_F\t1\t+", "MN908947.3\t12\t16\tp1_R\t1\t-"], lineEnd: "\r\n")
        XCTAssertEqual(staged.leftSuffix, "_F")
        XCTAssertEqual(staged.rightSuffix, "_R")
    }

    /// The suffixes come from every name of a BED with lone "\r" line ends.
    func testSuffixesAreReadFromEveryNameOfACROnlyBED() throws {
        let staged = try stage(lines: ["MN908947.3\t0\t4\tp1_F\t1\t+", "MN908947.3\t12\t16\tp1_R\t1\t-"], lineEnd: "\r")
        XCTAssertEqual(staged.leftSuffix, "_F")
        XCTAssertEqual(staged.rightSuffix, "_R")
    }

    // MARK: - Helpers

    private func assertDerivesEveryPrimer(lineEnd: String, line: UInt = #line) throws {
        let staged = try stage(lines: Self.primerLines, lineEnd: lineEnd)
        let fasta = try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8)
        // AAAACCCCGGGGTTTT: 4..<8 is CCCC, 8..<12 is GGGG (reverse complement CCCC), 0..<4 is AAAA, 12..<16 is TTTT
        // (reverse complement AAAA).
        let expected = """
            >amplicon_1_LEFT
            CCCC
            >amplicon_1_RIGHT
            CCCC
            >amplicon_2_LEFT
            AAAA
            >amplicon_2_RIGHT
            AAAA

            """
        XCTAssertEqual(fasta, expected, "one record for each of the four primers", line: line)
    }

    private func stage(lines: [String], lineEnd: String) throws -> ViralReconPrimerSelection {
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(
            in: temp, contents: ">MN908947.3\nAAAACCCCGGGGTTTT")
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(in: temp)
        try Data(lines.map { $0 + lineEnd }.joined().utf8).write(to: primerBundle.appendingPathComponent("primers.bed"))
        return try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: temp
        )
    }
}
