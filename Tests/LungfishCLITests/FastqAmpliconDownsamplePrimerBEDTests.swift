// FastqAmpliconDownsamplePrimerBEDTests.swift - The primer BED route's SAM-line rule, scheme reading and comparison
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// The fragment-end rule of truth_assign.py:36-91 on SAM lines (plan Lane detail, row L2), the BED name rule on both
/// ARTIC V5.3.2 BEDs, the comparison on a small truth, and the leaf's usage words and exit codes.
final class FastqAmpliconDownsamplePrimerBEDTests: XCTestCase {
    /// amp_1 spans 0 to 424 with an alternate LEFT at 30, amp_2 spans 350 to 774.
    private static let bed = """
        # a comment line
        MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+\tACGT
        MN908947.3\t30\t54\tamp_1_LEFT_alt1\t1\t+\tACGT
        MN908947.3\t400\t424\tamp_1_RIGHT_1\t1\t-\tACGT
        MN908947.3\t350\t374\tamp_2_LEFT_1\t2\t+\tACGT
        MN908947.3\t750\t774\tamp_2_RIGHT_1\t2\t-\tACGT
        """

    private func scheme() throws -> AmpliconPrimerScheme { try AmpliconPrimerScheme(bedText: Self.bed) }

    private func sam(_ unit: Int, _ flag: Int, _ position: Int, _ cigar: String) -> String {
        "\(unit)\t\(flag)\tMN908947.3\t\(position)\t60\t\(cigar)\t*\t0\t0\tACGT\tIIII"
    }

    private func place(_ lines: [String]) throws -> (amplicon: Int?, fragmentClass: AmpliconFragmentClass) {
        let records = lines.compactMap { AmpliconSAMRecord(line: Array($0.utf8)) }
        XCTAssertEqual(records.count, lines.count, "every line parses")
        return AmpliconFragmentEnds.place(records, scheme: try scheme(), tolerance: 10)
    }

    func testTheSchemeNamesAmpliconsBeforeTheLastLeftOrRightAndTakesTheOuterEnds() throws {
        let scheme = try scheme()
        XCTAssertEqual(scheme.amplicons.map(\.name), ["amp_1", "amp_2"])
        XCTAssertEqual(scheme.amplicons[0].start, 0)
        XCTAssertEqual(scheme.amplicons[0].end, 424)
        XCTAssertEqual(scheme.amplicons[0].leftStarts, [0, 30])
        XCTAssertEqual(scheme.amplicons[1].pool, "2")
        XCTAssertEqual(AmpliconPrimerScheme.amplicon(ofPrimer: "SARS-CoV-2_84_RIGHT_3")?.amplicon, "SARS-CoV-2_84")
        XCTAssertEqual(AmpliconPrimerScheme.amplicon(ofPrimer: "SARS-CoV-2_1_LEFT_1")?.isLeft, true)
    }

    func testABEDLineOutOfShapeIsRefusedNamingTheLine() {
        XCTAssertThrowsError(try AmpliconPrimerScheme(bedText: "MN908947.3\t0\t24\tamp_1_LEFT_1\t1")) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.message,
                           "Line 1 of the primer BED has 5 columns. A primer BED line has 6 or 7.")
        }
        XCTAssertThrowsError(try AmpliconPrimerScheme(bedText: "MN908947.3\t0\t24\tamp_1_FWD\t1\t+")) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.message,
                           "Line 1 of the primer BED names primer amp_1_FWD, which holds neither _LEFT nor _RIGHT.")
        }
        XCTAssertThrowsError(try AmpliconPrimerScheme(bedText: "MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+")) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.message,
                           "Amplicon amp_1 in the primer BED needs both a LEFT and a RIGHT primer.")
        }
    }

    func testBothARTICV532BEDsGive96Amplicons() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent(
            "Sources/LungfishApp/Resources/PrimerSchemes/ARTIC-SARS-CoV-2-V5.3.2.lungfishprimers/primers.bed"), encoding: .utf8)
        let appScheme = try AmpliconPrimerScheme(bedText: app)
        XCTAssertEqual(appScheme.primerCount, 192)
        XCTAssertEqual(appScheme.amplicons.count, 96)
        // The app's BED names amplicon 84 SARS-CoV-2_400_84 (column 4, line 167). Upstream names it SARS-CoV-2_84 and
        // adds SARS-CoV-2_84_RIGHT_3 at RIGHT_2's ends, 26048 to 26072 (R2-BIO C4). The extra line goes in here under
        // the app's name, so the two BEDs differ only by that alternate.
        let amplicon84 = try XCTUnwrap(appScheme.amplicons.first { $0.name == "SARS-CoV-2_400_84" })
        XCTAssertEqual(amplicon84.start, 25653)
        XCTAssertEqual(amplicon84.end, 26072)
        let extra = "MN908947.3\t26048\t26072\tSARS-CoV-2_400_84_RIGHT_3\t2\t-\tTGTTCAACACCAGTGTCTGTACTC"
        let upstream = try AmpliconPrimerScheme(bedText: app.hasSuffix("\n") ? app + extra + "\n" : app + "\n" + extra)
        XCTAssertEqual(upstream.primerCount, 193)
        XCTAssertEqual(upstream.amplicons.count, 96)
        let upstream84 = try XCTUnwrap(upstream.amplicons.first { $0.name == "SARS-CoV-2_400_84" })
        XCTAssertEqual(upstream84.rightEnds, amplicon84.rightEnds + [26072])
        XCTAssertEqual(upstream84.end, amplicon84.end, "an alternate at the same end leaves the outer ends")
    }

    func testFullPartialSpanUnmappedAndAlternateLines() throws {
        XCTAssertEqual(try place([sam(0, 0, 1, "424M")]).fragmentClass, .full)
        XCTAssertEqual(try place([sam(0, 16, 1, "400M2D22M")]).amplicon, 0, "one reverse ONT line gives both ends")
        let partial = try place([sam(0, 0, 1, "10S200M")])
        XCTAssertEqual(partial.fragmentClass, .partial)
        XCTAssertEqual(partial.amplicon, 0)
        XCTAssertEqual(try place([sam(0, 0, 1, "774M")]).fragmentClass, .span)
        XCTAssertNil(try place([sam(0, 0, 1, "774M")]).amplicon)
        XCTAssertEqual(try place([sam(0, 4, 0, "*")]).fragmentClass, .unmapped)
        let alternate = try place([sam(0, 0, 31, "394M")])
        XCTAssertEqual(alternate.fragmentClass, .full, "the alternate LEFT at 30 is an outer end")
        XCTAssertEqual(alternate.amplicon, 0)
    }

    /// F3 item 2: a fragment whose primers were trimmed starts at the LEFT primer's inner end and ends at the RIGHT
    /// primer's inner start, and still places full on its amplicon, as a single read, with one end trimmed, or as a pair.
    func testATrimmedPrimerFragmentStillPlacesOnItsAmplicon() throws {
        let trimmed = try place([sam(0, 0, 375, "376M")])
        XCTAssertEqual(trimmed.fragmentClass, .full, "374 to 750 is amp_2 less both primers")
        XCTAssertEqual(trimmed.amplicon, 1)
        let oneEnd = try place([sam(0, 16, 351, "400M")])
        XCTAssertEqual(oneEnd.fragmentClass, .full, "350 to 750 keeps the LEFT primer and lost the RIGHT one")
        XCTAssertEqual(oneEnd.amplicon, 1)
        let pair = try place([sam(1, 99, 375, "150M"), sam(1, 147, 601, "150M")])
        XCTAssertEqual(pair.fragmentClass, .full, "the forward mate starts at 374 and the reverse mate ends at 750")
        XCTAssertEqual(pair.amplicon, 1)
    }

    /// F3 items 1 and 2: the ends are the aligned reference span, so soft and hard clips of any length (an adapter and
    /// barcode) and insertions never move them, and an end 11 bases past a primer's inner end is not at the primer, so
    /// the read is partial (R-BIO-1).
    func testClipsNeverMoveTheEndsAndAnEndPastThePrimerIsPartial() throws {
        let clipped = try place([sam(0, 0, 375, "70S100M5I276M40S")])
        XCTAssertEqual(clipped.fragmentClass, .full, "the clips and the insertion take no reference")
        XCTAssertEqual(clipped.amplicon, 1)
        XCTAssertEqual(try place([sam(0, 16, 375, "12H376M3H")]).fragmentClass, .full)
        let past = try place([sam(0, 0, 386, "389M")])
        XCTAssertEqual(past.fragmentClass, .partial, "385 is 11 past amp_2's LEFT inner end at 374, and 774 meets its RIGHT")
        XCTAssertEqual(past.amplicon, 1)
    }

    func testAPairIsTwoLinesAndOneUnmappedMateLeavesOneEnd() throws {
        let pair = try place([sam(1, 99, 351, "150M"), sam(1, 147, 625, "150M")])
        XCTAssertEqual(pair.fragmentClass, .full)
        XCTAssertEqual(pair.amplicon, 1)
        let oneMate = try place([sam(2, 73, 1, "150M"), sam(2, 133, 1, "*")])
        XCTAssertEqual(oneMate.fragmentClass, .partial, "the forward mate's start meets amp_1's LEFT")
        XCTAssertEqual(oneMate.amplicon, 0)
    }

    func testSecondaryAndSupplementaryLinesAreIgnored() throws {
        let placed = try place([sam(3, 0, 1, "424M"), sam(3, 256, 351, "424M"), sam(3, 2048, 351, "424M")])
        XCTAssertEqual(placed.fragmentClass, .full)
        XCTAssertEqual(placed.amplicon, 0)
    }

    func testTheAssignerGroupsAdjacentLinesAcrossChunksAndRefusesADottedName() throws {
        let text = ["@HD\tVN:1.6", "@SQ\tSN:MN908947.3\tLN:29903",
                    sam(0, 0, 1, "424M"), sam(1, 99, 351, "150M"), sam(1, 147, 625, "150M"), sam(2, 4, 0, "*"),
                    sam(3, 0, 1, "774M")].joined(separator: "\r\n")
        var assigner = AmpliconSAMAssigner(scheme: try scheme(), unitCount: 5, tolerance: 10)
        let bytes = Array(text.utf8)
        for start in stride(from: 0, to: bytes.count, by: 7) {
            assigner.consume(Data(bytes[start..<min(start + 7, bytes.count)]))
        }
        assigner.finish()
        XCTAssertNil(assigner.problem)
        XCTAssertEqual(assigner.amplicons, [0, 1, -1, -1, -1])
        XCTAssertEqual(assigner.classCounts, [.full: 2, .unmapped: 2, .span: 1], "unit 4, named by no line, counts unmapped")

        var dotted = AmpliconSAMAssigner(scheme: try scheme(), unitCount: 2, tolerance: 10)
        dotted.consume(Data("SRR1.7.1\t99\tMN908947.3\t351\t60\t150M\t*\t0\t0\tA\tI\n".utf8))
        XCTAssertTrue(dotted.problem?.hasPrefix("minimap2 wrote a line that is not a SAM alignment named by unit") == true)

        var apart = AmpliconSAMAssigner(scheme: try scheme(), unitCount: 2, tolerance: 10)
        apart.consume(Data([sam(0, 0, 1, "424M"), sam(1, 0, 1, "424M"), sam(0, 0, 1, "424M"), ""].joined(separator: "\n").utf8))
        XCTAssertEqual(apart.problem, "minimap2 wrote the lines of unit 0 apart, so its ends cannot be read.")
    }

    func testTheComparisonOnASmallTruth() throws {
        let comparison = AmpliconRouteComparison(
            bedAmplicons: [0, 0, 0, 0, 0, 1, 1, 1, 1, 1, -1],
            deNovoGroupOfUnit: [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, -1], deNovoNames: ["c1", "c2"],
            keptBED: [true, true, true, false, false, true, true, true, false, false, true],
            keptDeNovo: [true, true, true, true, true, false, false, false, false, false, true],
            scheme: try scheme(), cap: 3
        )
        XCTAssertEqual(comparison.purity, 0.9, accuracy: 1e-9)
        XCTAssertEqual(comparison.completeness, 0.9, accuracy: 1e-9)
        XCTAssertEqual(comparison.sharedMainGroups, 0)
        XCTAssertEqual(comparison.ampliconsAtZero, ["amp_2"])
        XCTAssertEqual(comparison.ampliconsUnder90, ["amp_2"])
        XCTAssertEqual(comparison.ampliconsOver110, ["amp_1"])
        XCTAssertEqual(comparison.rows[0], .init(amplicon: "amp_1", bedUnits: 5, mainGroup: "c1", mainShare: 0.8,
                                                 deNovoGroups: 2, keptBED: 3, keptDeNovo: 5))
        let lines = comparison.tsv().split(separator: "\n")
        XCTAssertEqual(lines[0], "amplicon\tbed_units\tmain_denovo_group\tmain_share\tdenovo_groups\tkept_bed\tkept_denovo")
        XCTAssertEqual(lines[2], "amp_2\t5\tc2\t1.0000\t1\t3\t0")
        XCTAssertEqual(lines[3], "# purity\t0.9000")
    }

    /// SF1 of reviews/L2.md: the rule reads the contig, so a line on another contig never takes an amplicon of this one,
    /// and a scheme on two contigs places each line among its own contig's amplicons.
    func testALineOnAnotherContigNeverTakesAnAmpliconOfThisOne() throws {
        let twoContigs = try AmpliconPrimerScheme(bedText: """
            MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+
            MN908947.3\t400\t424\tamp_1_RIGHT_1\t1\t-
            OTHER.1\t500\t524\tother_1_LEFT_1\t1\t+
            OTHER.1\t900\t924\tother_1_RIGHT_1\t1\t-
            """)
        func place(_ contig: String, _ position: Int, _ cigar: String) -> (amplicon: Int?, fragmentClass: AmpliconFragmentClass) {
            let line = "0\t0\t\(contig)\t\(position)\t60\t\(cigar)\t*\t0\t0\tACGT\tIIII"
            let records = [line].compactMap { AmpliconSAMRecord(line: Array($0.utf8)) }
            return AmpliconFragmentEnds.place(records, scheme: twoContigs, tolerance: 10)
        }
        XCTAssertEqual(place("MN908947.3", 1, "424M").amplicon, 0)
        let elsewhere = place("OTHER.1", 1, "424M")
        XCTAssertNil(elsewhere.amplicon, "amp_1's coordinates on OTHER.1 are not amp_1")
        XCTAssertEqual(elsewhere.fragmentClass, .span)
        XCTAssertEqual(place("OTHER.1", 501, "424M").amplicon, 1)
        XCTAssertNil(place("MN908947.3", 501, "424M").amplicon, "other_1's coordinates on MN908947.3 are not other_1")
        XCTAssertNil(place("decoy", 1, "424M").amplicon, "a contig no amplicon names places nothing")
        let mates = ["0\t99\tMN908947.3\t1\t60\t150M\t=\t275\t0\tA\tI", "0\t147\tOTHER.1\t275\t60\t150M\t=\t1\t0\tA\tI"]
            .compactMap { AmpliconSAMRecord(line: Array($0.utf8)) }
        XCTAssertNil(AmpliconFragmentEnds.place(mates, scheme: twoContigs, tolerance: 10).amplicon,
                     "mates on two contigs explain no amplicon")
    }

    func testThePresetFollowsThePlatform() {
        XCTAssertEqual(AmpliconPrimerBEDStage.preset(for: .ont), "map-ont")
        XCTAssertEqual(AmpliconPrimerBEDStage.preset(for: .illumina), "sr")
    }

    // MARK: - The leaf

    func testTheLeafMapsFlagsToOptionsAndUsageErrorsTo64() throws {
        let leaf = try FastqAmpliconDownsampleSubcommand.parse([
            "reads.fastq", "--output", "child.lungfishfastq", "--cap", "50", "--platform", "ont", "--floor", "none",
            "--threads", "1", "--unassigned", "drop", "--centroid-merge-identity", "0",
        ])
        let options = try leaf.options()
        XCTAssertEqual(options.cap, 50)
        XCTAssertEqual(options.platform, .ont)
        XCTAssertFalse(options.qualityFloor)
        XCTAssertEqual(options.unassigned, .drop)
        XCTAssertNil(options.centroidMergeIdentity, "0 is off")

        for arguments in [["--primer-bed", "p.bed"], ["--compare-de-novo"], ["--platform", "pacbio"], ["--cap", "0"]] {
            let parsed = try FastqAmpliconDownsampleSubcommand.parse(["reads.fastq", "--output", "c.lungfishfastq"] + arguments)
            XCTAssertThrowsError(try parsed.options(), "\(arguments)") { error in
                XCTAssertEqual(FastqAmpliconDownsampleSubcommand.exitCode(of: error), 64, "\(arguments)")
            }
        }
        XCTAssertEqual(FastqAmpliconDownsampleSubcommand.exitCode(of: AmpliconInputRefusal("x", recordNumber: 1)), 65)
        XCTAssertEqual(FastqAmpliconDownsampleSubcommand.exitCode(of: AmpliconDownsampleError.failed("x")), 1)
        XCTAssertEqual(FastqAmpliconDownsampleSubcommand.exitCode(of: CancellationError()), 125)
    }
}
