// AmpliconPrimerSchemeSpecTests.swift - The downsampler reads catalogue BEDs as the ARTIC primer scheme spec writes them
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// F10 brief item 3 (D2 section 4 and 7). The PrimalScheme catalogue writes 7 or 8 columns, may give one amplicon's
/// primers two name prefixes, may hold PROBE rows and may tile several contigs. The reader takes 4 to 8 columns and
/// ignores the 8th. When every primer name follows the spec (`{prefix}_{number}_{LEFT|RIGHT|PROBE}` with a primer number
/// or ARTIC `_alt` tails) it pairs primers by contig and amplicon number, as primalbedtools does, and names the amplicon
/// by its sorted prefixes joined with "-". Otherwise it keeps today's rule (QIAseq names such as `QIAseq_221-2_LEFT`).
final class AmpliconPrimerSchemeSpecTests: XCTestCase {
    /// The first amplicon of artic-inrb-mpox/2500/v1.0.1: its LEFT and RIGHT primers carry different prefixes, and the
    /// catalogue adds an 8th column.
    func testAnEightColumnBEDWithTwoPrefixesForOneAmpliconPairsByNumber() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            # artic-bed-version v3.0
            MT903345\t52\t80\t2o0fvmwf_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGTACGTACGT\tpw=1.0
            MT903345\t2470\t2496\t359ba5b8_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGTACGTAC\tpw=1.0
            MT903345\t2300\t2326\t2o0fvmwf_2_LEFT_1\t2\t+\tACGTACGTACGTACGTACGTACGTAC\t
            MT903345\t4700\t4726\t2o0fvmwf_2_RIGHT_1\t2\t-\tACGTACGTACGTACGTACGTACGTAC\tpc=3
            """)
        XCTAssertEqual(scheme.primerCount, 4)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["2o0fvmwf-359ba5b8_1", "2o0fvmwf_2"])
        XCTAssertEqual(scheme.amplicons[0].start, 52)
        XCTAssertEqual(scheme.amplicons[0].end, 2496)
        XCTAssertEqual(scheme.amplicons[1].pool, "2")
    }

    /// A PROBE row places no read, so the reader skips it.
    func testAProbeRowIsSkipped() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            ref\t10\t30\tqpcr_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGT
            ref\t60\t80\tqpcr_1_PROBE_1\t1\t+\tACGTACGTACGTACGTACGT
            ref\t120\t140\tqpcr_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGT
            """)
        XCTAssertEqual(scheme.primerCount, 2)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["qpcr_1"])
        XCTAssertEqual(scheme.amplicons[0].end, 140)
    }

    /// A segmented scheme numbers amplicons per contig. Amplicon 1 of each segment is its own amplicon, placed only
    /// among its own contig's amplicons.
    func testAmpliconNumbersCountPerContig() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            PB2\t10\t30\tfluPB2_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGT
            PB2\t500\t520\tfluPB2_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGT
            PB1\t12\t32\tfluPB1_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGT
            PB1\t480\t500\tfluPB1_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGT
            """)
        XCTAssertEqual(scheme.amplicons.count, 2)
        XCTAssertEqual(Set(scheme.amplicons.map(\.name)), ["fluPB2_1", "fluPB1_1"])
        XCTAssertEqual(scheme.ampliconIndicesByContig["PB2"]?.count, 1)
        XCTAssertEqual(scheme.ampliconIndicesByContig["PB1"]?.count, 1)
    }

    /// Two contigs that share a prefix and a number still give two amplicons, and their names stay apart.
    func testOneNameOnTwoContigsGivesTwoAmpliconsWithDistinctNames() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            A.1\t10\t30\tscheme_1_LEFT_1\t1\t+
            A.1\t500\t520\tscheme_1_RIGHT_1\t1\t-
            B.1\t10\t30\tscheme_1_LEFT_1\t1\t+
            B.1\t500\t520\tscheme_1_RIGHT_1\t1\t-
            """)
        XCTAssertEqual(scheme.amplicons.count, 2)
        XCTAssertEqual(Set(scheme.amplicons.map(\.name)).count, 2, "\(scheme.amplicons.map(\.name))")
        XCTAssertEqual(Set(scheme.amplicons.map(\.contig)), ["A.1", "B.1"])
    }

    /// QIAseq names (`QIAseq_221-2_LEFT`) are not spec names, so today's rule pairs them, as before.
    func testNamesOutsideTheSpecKeepTodaysRule() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            MN908947.3\t27\t51\tQIAseq_221_LEFT\t1\t+
            MN908947.3\t31\t56\tQIAseq_221-2_LEFT\t1\t+
            MN908947.3\t280\t300\tQIAseq_221_RIGHT\t1\t-
            MN908947.3\t282\t302\tQIAseq_221-2_RIGHT\t1\t-
            """)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["QIAseq_221", "QIAseq_221-2"])
    }

    /// The built-in QIAseq BED names an alternate primer `QIAseq_24-2_LEFT` with no `QIAseq_24-2_RIGHT`. Under the older
    /// rule alone that amplicon had no RIGHT primer and the built-in scheme was refused. An alternate with no partner of
    /// its own joins the amplicon its name stems from, as the import's amplicon count already folds `-2` tags.
    func testAQIAseqAlternateWithNoPartnerJoinsItsAmplicon() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            MN908947.3\t3317\t3345\tQIAseq_24-2_LEFT\t2\t+
            MN908947.3\t3367\t3397\tQIAseq_24_LEFT\t2\t+
            MN908947.3\t3562\t3585\tQIAseq_24_RIGHT\t2\t-
            MN908947.3\t3700\t3720\tQIAseq_210_LEFT\t1\t+
            MN908947.3\t3950\t3970\tQIAseq_210-2_RIGHT\t1\t-
            """)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["QIAseq_24", "QIAseq_210"])
        XCTAssertEqual(scheme.amplicons[0].leftStarts, [3317, 3367], "alternates stay in BED order")
        XCTAssertEqual(scheme.amplicons[1].end, 3970)
    }

    /// The app's ARTIC V5.3.2 names (`SARS-CoV-2_400_1_LEFT_1`) hold an underscore in the prefix, so today's rule names
    /// the amplicons, exactly as before F10.
    func testTheAppsV532NamesKeepTheirAmpliconNames() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            MN908947.3\t47\t78\tSARS-CoV-2_400_1_LEFT_1\t1\t+
            MN908947.3\t419\t447\tSARS-CoV-2_400_1_RIGHT_1\t1\t-
            """)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["SARS-CoV-2_400_1"])
    }

    /// Old ARTIC scheme.bed files have 5 columns (pool name, no strand). The downsampler reads names, not strands.
    func testAFiveColumnARTICSchemeBEDReads() throws {
        let scheme = try AmpliconPrimerScheme(bedText: """
            MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1
            MN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1
            MN908947.3\t320\t342\tnCoV-2019_2_LEFT_alt1\tnCoV-2019_2
            MN908947.3\t704\t726\tnCoV-2019_2_RIGHT\tnCoV-2019_2
            """)
        XCTAssertEqual(scheme.amplicons.map(\.name), ["nCoV-2019_1", "nCoV-2019_2"])
        XCTAssertEqual(scheme.amplicons[0].pool, "nCoV-2019_1")
    }

    /// A BED saved on Windows ends lines with CRLF, and Excel for Mac with a lone CR. Both read line by line, so the
    /// line numbers in a refusal stay right.
    func testCRLFAndLoneCRLinesRead() throws {
        let lines = ["MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+", "MN908947.3\t400\t424\tamp_1_RIGHT_1\t1\t-"]
        for end in ["\r\n", "\r"] {
            let scheme = try AmpliconPrimerScheme(bedText: lines.joined(separator: end) + end)
            XCTAssertEqual(scheme.amplicons.map(\.name), ["amp_1"], end.debugDescription)
            XCTAssertEqual(scheme.amplicons[0].end, 424)
        }
        XCTAssertThrowsError(try AmpliconPrimerScheme(bedText: lines[0] + "\r\nMN908947.3\t400\r\n", fileName: "w.bed")) {
            XCTAssertEqual(($0 as? AmpliconInputRefusal)?.message, "Line 2 of w.bed has 2 columns. A primer BED line has 4 to 8.")
        }
    }

    /// A line with more than 8 columns, or fewer than 4, is refused naming the line.
    func testALineOfNineColumnsIsRefusedNamingTheLine() {
        XCTAssertThrowsError(try AmpliconPrimerScheme(
            bedText: "ref\t10\t30\tx_1_LEFT_1\t1\t+\tACGT\tpw=1\textra", fileName: "lab.bed")) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.message,
                           "Line 1 of lab.bed has 9 columns. A primer BED line has 4 to 8.")
        }
        XCTAssertThrowsError(try AmpliconPrimerScheme(bedText: "ref\t10\t30", fileName: "lab.bed")) { error in
            XCTAssertEqual((error as? AmpliconInputRefusal)?.message,
                           "Line 1 of lab.bed has 3 columns. A primer BED line has 4 to 8.")
        }
    }
}
