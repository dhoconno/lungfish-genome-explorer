import Foundation
import XCTest
@testable import LungfishWorkflow

final class ViralReconPrimerStagerTests: XCTestCase {
    /// References arrive as `.bgz` and `.gzip` as well as `.gz`.
    func testPrimerStagerDerivesPrimerFastaFromAlternateGzipExtensions() throws {
        for ext in ["gz", "bgz", "gzip"] {
            let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: tempDirectory) }
            let referenceFASTA = try ViralReconWorkflowTestFixtures.writeGzippedReferenceFASTA(
                in: tempDirectory,
                named: "sequence.fa.\(ext)",
                contents: """
                >MN908947.3
                AAAACCCCGGGGTTTT
                """
            )
            let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
                in: tempDirectory,
                bed: """
                MN908947.3\t4\t8\tamplicon_1_LEFT\t1\t+
                MN908947.3\t8\t12\tamplicon_1_RIGHT\t1\t-
                """
            )

            let staged = try ViralReconPrimerStager.stage(
                primerBundleURL: primerBundle,
                referenceFASTAURL: referenceFASTA,
                referenceName: "MN908947.3",
                destinationDirectory: tempDirectory
            )

            let fasta = try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8)
            XCTAssertTrue(fasta.contains(">amplicon_1_LEFT\nCCCC"), "extension .\(ext): \(fasta)")
        }
    }

    /// The atoplex scheme names primers `200BP-nCoV000-F` / `-R`.
    func testPrimerStagerInfersDashForwardReverseSuffixes() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(in: tempDirectory)
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: """
            MN908947.3\t0\t8\t200BP-nCoV001-F\t1\t+
            MN908947.3\t12\t20\t200BP-nCoV001-R\t1\t-
            """
        )

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertEqual(staged.leftSuffix, "-F")
        XCTAssertEqual(staged.rightSuffix, "-R")
    }

    /// ARTIC V5.3.2 names primers `SARS-CoV-2_400_1_LEFT_1`, with a trailing
    /// alt-primer index after the orientation token.
    func testPrimerStagerInfersSuffixesForArticV5NamesWithAltIndex() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(in: tempDirectory)
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: """
            MN908947.3\t0\t8\tSARS-CoV-2_400_1_LEFT_1\t1\t+
            MN908947.3\t12\t20\tSARS-CoV-2_400_1_RIGHT_0\t1\t-
            """
        )

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertEqual(staged.leftSuffix, "_LEFT")
        XCTAssertEqual(staged.rightSuffix, "_RIGHT")
    }

    func testPrimerStagerDerivesPrimerFastaFromGzippedReference() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeGzippedReferenceFASTA(
            in: tempDirectory,
            contents: """
            >MN908947.3
            AAAACCCCGGGGTTTT
            """
        )
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: """
            MN908947.3\t4\t8\tamplicon_1_LEFT\t1\t+
            MN908947.3\t8\t12\tamplicon_1_RIGHT\t1\t-
            """
        )

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertTrue(staged.derivedFasta)
        let fasta = try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8)
        XCTAssertTrue(fasta.contains(">amplicon_1_LEFT\nCCCC"), fasta)
        XCTAssertTrue(fasta.contains(">amplicon_1_RIGHT\nCCCC"), fasta)
    }

    func testPrimerStagerDerivesPrimerFastaWhenBundleHasOnlyBed() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        let fixtureReferenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(in: tempDirectory)
        let fixturePrimerBundleWithoutFasta = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(in: tempDirectory)

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: fixturePrimerBundleWithoutFasta,
            referenceFASTAURL: fixtureReferenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertTrue(staged.derivedFasta)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(staged.fastaURL).path))
        XCTAssertTrue(try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8).contains(">"))
    }

    func testPrimerStagerReadsGzippedReference() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let plainReference = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(in: tempDirectory)
        let compressedReference = tempDirectory.appendingPathComponent("sequence.fa.gz")
        try ViralReconWorkflowTestFixtures.gzip(plainReference, to: compressedReference)
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(in: tempDirectory)

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: compressedReference,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertTrue(staged.derivedFasta)
        let fasta = try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8)
        XCTAssertTrue(fasta.contains(">amplicon_1_LEFT\nACGTACGT"))
    }

    /// The primers sit on `contigB`, the reference's second record, so a FASTA cut from its first record would differ. A BED
    /// that names two sequences is refused by the resolver before the stager reads it (PrimerSchemeSeveralSequencesBEDTests).
    func testPrimerStagerDerivesPrimerFastaFromBedContigColumn() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(
            in: tempDirectory,
            contents: """
            >contigA
            AAAACCCCGGGGTTTT
            >contigB
            TTTTGGGGCCCCAAAA
            """
        )
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: """
            contigB\t4\t8\tamplicon_1_LEFT\t1\t+
            contigB\t8\t12\tamplicon_1_RIGHT\t1\t+
            """
        )

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        let fasta = try String(contentsOf: XCTUnwrap(staged.fastaURL), encoding: .utf8)
        XCTAssertTrue(fasta.contains(">amplicon_1_LEFT\nGGGG"))
        XCTAssertTrue(fasta.contains(">amplicon_1_RIGHT\nCCCC"))
    }

    func testPrimerStagerInfersShortForwardReverseSuffixes() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(in: tempDirectory)
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: """
            MN908947.3\t0\t8\tamplicon_1_F\t1\t+
            MN908947.3\t12\t20\tamplicon_1_R\t1\t-
            """
        )

        let staged = try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )

        XCTAssertEqual(staged.leftSuffix, "_F")
        XCTAssertEqual(staged.rightSuffix, "_R")
    }

    // The wizard showed "StageError error 1" when the reference held another
    // sequence name. The message must name the contig the BED asked for.
    func testPrimerStagerNamesTheMissingContigWhenTheReferenceDiffers() throws {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let referenceFASTA = try ViralReconWorkflowTestFixtures.writeReferenceFASTA(
            in: tempDirectory,
            contents: """
            >NC_045512.2
            AAAACCCCGGGGTTTT
            """
        )
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(
            in: tempDirectory,
            bed: "MN908947.3\t4\t8\tamplicon_1_LEFT\t1\t+\n"
        )

        XCTAssertThrowsError(try ViralReconPrimerStager.stage(
            primerBundleURL: primerBundle,
            referenceFASTAURL: referenceFASTA,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )) { error in
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("MN908947.3"), message)
            XCTAssertTrue(message.contains("NC_045512.2"), message)
            XCTAssertFalse(message.contains("error 1"), message)
        }
    }

    // MARK: - Lines that are no primer line (REV-F10 B1, KNOWN-ISSUES-BIO.md item 7)

    // nf-core/viralrecon's COLLAPSE_PRIMERS (`bin/collapse_primer_bed.py`) unpacks six tab columns from every line of the
    // file, so a `#` comment, a `track` or `browser` header or a blank line stops it with "expected 6, got 1" even in a BED of
    // six columns. The staged copy holds the primer lines and nothing else.

    private static let primerLines = "MN908947.3\t0\t8\tamplicon_1_LEFT\t1\t+\nMN908947.3\t12\t20\tamplicon_1_RIGHT\t1\t-\n"

    /// The BED `stageBEDOnly` stages for a bundle whose `primers.bed` is exactly `bed`, bytes as given.
    private func stagedBED(from bed: String) throws -> String {
        let tempDirectory = try ViralReconWorkflowTestFixtures.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let primerBundle = try ViralReconWorkflowTestFixtures.writePrimerBundleWithoutFasta(in: tempDirectory)
        try Data(bed.utf8).write(to: primerBundle.appendingPathComponent("primers.bed"))
        let staged = try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: primerBundle,
            referenceName: "MN908947.3",
            destinationDirectory: tempDirectory
        )
        return try String(contentsOf: staged.bedURL, encoding: .utf8)
    }

    func testASixColumnBEDWithACommentLineStagesWithoutIt() throws {
        for lineEnd in ["\n", "\r\n", "\r"] {
            let bed = "# ARTIC primer scheme" + lineEnd + Self.primerLines.replacingOccurrences(of: "\n", with: lineEnd)
            XCTAssertEqual(try stagedBED(from: bed), Self.primerLines, "line end \(Array(lineEnd.utf8))")
        }
    }

    func testASixColumnBEDWithTrackAndBrowserLinesStagesWithoutThem() throws {
        let bed = "browser position MN908947.3:1-100\ntrack name=\"primers\" description=\"ARTIC\"\n" + Self.primerLines
        XCTAssertEqual(try stagedBED(from: bed), Self.primerLines)
    }

    func testBlankLinesOfASixColumnBEDStageWithoutThem() throws {
        let first = "MN908947.3\t0\t8\tamplicon_1_LEFT\t1\t+\n"
        let second = "MN908947.3\t12\t20\tamplicon_1_RIGHT\t1\t-\n"
        XCTAssertEqual(try stagedBED(from: first + "\n\n" + second + "\n\n"), Self.primerLines)
        XCTAssertEqual(try stagedBED(from: "\n" + first + "   \n" + second), Self.primerLines)
    }

    /// A BED with a sequence column keeps its first six columns, as before, and loses its header lines too.
    func testASevenColumnBEDWithHeaderLinesStagesAsSixColumnsWithoutThem() throws {
        let bed = "# artic-bed-version v3.0\ntrack name=\"primers\"\n"
            + "MN908947.3\t0\t8\tamplicon_1_LEFT\t1\t+\tACGTACGT\n"
            + "MN908947.3\t12\t20\tamplicon_1_RIGHT\t1\t-\tTTGGCCAA\tpw=1.0\n"
        XCTAssertEqual(try stagedBED(from: bed), Self.primerLines)
    }

    /// A BED that holds only primer lines of six columns or fewer is copied as it is, line ends and all.
    func testABEDWithOnlyPrimerLinesIsStagedByteForByte() throws {
        for lineEnd in ["\n", "\r\n"] {
            let bed = Self.primerLines.replacingOccurrences(of: "\n", with: lineEnd)
            XCTAssertEqual(try stagedBED(from: bed), bed, "line end \(Array(lineEnd.utf8))")
        }
        let noFinalNewline = String(Self.primerLines.dropLast())
        XCTAssertEqual(try stagedBED(from: noFinalNewline), noFinalNewline)
    }
}
