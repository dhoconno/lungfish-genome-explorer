// AnnotationEndPastSequenceTests+AcrossOriginOrder.swift - The order of a GFF3 feature's parts across a circular origin
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GFF3ORIGIN, probe P1 of the BIO ruling on the under-rated rows (items 7 and 8). On a circular record of 5,000 bases
// (`ExtractTopologyAllRoutesTests.bases`), GFF3 writes a feature across the origin with its end past the length.
// GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS: an mRNA whose intron spans the origin stored its own line's two parts as
// its blocks, 1..200 and 4,801..5,000, so its transcript held the intron. GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART: a
// CDS across the origin reloaded its phase on its 3' part. Every expected sequence here was counted by hand from the wrapped
// bases by a Python script that does not use LGE (the lane report's measurement table).

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension AnnotationEndPastSequenceTests {

    /// Probe P1's file. A plus CDS 4,901..5,100 of phase 1 partial at its 5' end, a minus CDS 4,951..5,050 of phase 2
    /// partial at its 5' end, and a plus and a minus mRNA 4,801..5,200 whose exons 4,801..4,900 and 5,101..5,200 leave an
    /// intron 4,901..5,100 across the origin.
    static let acrossOriginProbe = """
    ##gff-version 3
    ##sequence-region topo 1 5000
    topo\tprobe\tregion\t1\t5000\t.\t+\t.\tID=topo;Is_circular=true
    topo\tprobe\tCDS\t4901\t5100\t.\t+\t1\tID=cdsA;Name=cdsA;start_range=.,4901;partial=true
    topo\tprobe\tCDS\t4951\t5050\t.\t-\t2\tID=cdsB;Name=cdsB;end_range=5050,.;partial=true
    topo\tprobe\tmRNA\t4801\t5200\t.\t+\t.\tID=txC;Name=txC
    topo\tprobe\texon\t4801\t4900\t.\t+\t.\tID=txC-e1;Parent=txC
    topo\tprobe\texon\t5101\t5200\t.\t+\t.\tID=txC-e2;Parent=txC
    topo\tprobe\tmRNA\t4801\t5200\t.\t-\t.\tID=txD;Name=txD
    topo\tprobe\texon\t4801\t4900\t.\t-\t.\tID=txD-e1;Parent=txD
    topo\tprobe\texon\t5101\t5200\t.\t-\t.\tID=txD-e2;Parent=txD

    """

    /// Bases 4,801..4,900 and then 101..200, the plus mRNA's two exons without the intron (hand count).
    static let plusTranscript = "CTCAATGTGCAGGGGCGTCAACACGAACAGCCCCTATGGATGATTCGTGCCGATTAGACACTAATCGGGGGGTCTCGTCCTACTAGCCCG"
        + "ATATATCGGATGGTCAAGACTATGGTGTGACAGCCTTCATCGGCATGTCCTGTTAACGGCTGAGTGAGGCTAGCGCCCGGCCCGGGTAATTATGGTATCAGCTGCGCCTC"

    /// The reverse complement of the plus transcript, the minus mRNA read 5' to 3' (hand count).
    static let minusTranscript = "GAGGCGCAGCTGATACCATAATTACCCGGGCCGGGCGCTAGCCTCACTCAGCCGTTAACAGGACATGCCGATGAAGGCTGTCACACCATAG"
        + "TCTTGACCATCCGATATATCGGGCTAGTAGGACGAGACCCCCCGATTAGTGTCTAATCGGCACGAATCATCCATAGGGGCTGTTCGTGTTGACGCCCCTGCACATTGAG"

    /// The plus CDS read from base 4,902, its 5' part 4,901..5,000 first and 1..100 after it (hand count).
    static let plusProtein = "SSILRRIVRPTRSGQRGRPELPVSCQRFCG*RAQRVKTVFAVQDLTPVCNT*FHSCFTITTAKSGY"

    /// The minus CDS read 5' to 3' from 50 down to 1, then 5,000 down to 4,951, skipping its first 2 bases (hand count).
    static let minusProtein = "AYWG*ILHREHSLHTLGALTTEPLT*HRKLRT"

    /// The protein the viewer's translation track shows, read from the stored parts as the track reads them.
    func trackProtein(_ name: String, in bundle: URL) throws -> String? {
        TranslationEngine.translateCDS(annotation: try record(name, in: bundle).toAnnotation()) { start, end in
            let clampedEnd = min(end, 5000)
            return start < clampedEnd ? ExtractTopologyAllRoutesTests.provider("topo", start, clampedEnd) : nil
        }?.protein
    }

    /// GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS. Each mRNA stores one block for each exon, 101..200 and 4,801..4,900,
    /// and Extract gives the two exons in reading order without the intron, on either strand. Nothing was cut, so nothing warns.
    func testAnMRNAWhoseIntronSpansTheOriginStoresItsExonsAndExtractsWithoutTheIntron() async throws {
        let bundle = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        for name in ["txC", "txD"] {
            let stored = try record(name, in: bundle)
            XCTAssertEqual([stored.blockSizes, stored.blockStarts], ["100,100", "100,4800"], "\(name): one block for each exon")
        }
        XCTAssertEqual(try extract("txC", in: bundle).nucleotideSequence, Self.plusTranscript)
        XCTAssertEqual(try extract("txD", in: bundle).nucleotideSequence, Self.minusTranscript)
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
    }

    /// GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART. A CDS across the origin keeps its phase on its 5' part, so Extract and
    /// the translation track both give the protein of the hand count, on either strand.
    func testACDSPartialAtIts5PrimeEndAcrossTheOriginTranslatesInItsFrame() async throws {
        let bundle = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        XCTAssertEqual(try extract("cdsA", in: bundle).proteinSequence, Self.plusProtein, "Extract, plus CDS")
        XCTAssertEqual(try extract("cdsB", in: bundle).proteinSequence, Self.minusProtein, "Extract, minus CDS")
        XCTAssertEqual(try trackProtein("cdsA", in: bundle), Self.plusProtein, "translation track, plus CDS")
        XCTAssertEqual(try trackProtein("cdsB", in: bundle), Self.minusProtein, "translation track, minus CDS")
    }

    /// A spliced CDS of two lines whose intron spans the origin (the merged path through `placed`). Before, its parts did
    /// not meet at the origin, so it was cut at base 5,000 with a warning. Its bases are the plus mRNA's two exons without
    /// the intron, and the minus CDS reads their reverse complement. The expected proteins were counted by a Python script
    /// that uses no LGE code (the BIO review of lane GFF3ORIGIN, `recount2.py`), not taken from LGE.
    static let splicedCDSProbe = """
    ##gff-version 3
    topo\tprobe\tCDS\t4801\t4900\t.\t+\t0\tID=cdsE;Name=cdsE
    topo\tprobe\tCDS\t5101\t5200\t.\t+\t2\tID=cdsE;Name=cdsE
    topo\tprobe\tCDS\t4801\t4900\t.\t-\t2\tID=cdsF;Name=cdsF
    topo\tprobe\tCDS\t5101\t5200\t.\t-\t0\tID=cdsF;Name=cdsF

    """

    func testASplicedCDSWhoseIntronSpansTheOriginExtractsItsExonsAndTranslates() async throws {
        let bundle = try await build("spliced.gff3", Self.splicedCDSProbe, circular: true)
        let plus = try extract("cdsE", in: bundle), minus = try extract("cdsF", in: bundle)
        XCTAssertEqual(plus.nucleotideSequence, Self.plusTranscript, "plus spliced CDS, bases")
        XCTAssertEqual(plus.proteinSequence, "LNVQGRQHEQPLWMIRAD*TLIGGSRPTSPIYRMVKTMV*QPSSACPVNG*VRLAPGPGNYGISCA", "plus spliced CDS, protein")
        XCTAssertEqual(minus.nucleotideSequence, Self.minusTranscript, "minus spliced CDS, bases")
        XCTAssertEqual(minus.proteinSequence, "EAQLIP*LPGPGASLTQPLTGHADEGCHTIVLTIRYIGLVGRDPPISV*SARIIHRGCSC*RPCTL", "minus spliced CDS, protein")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [], "nothing was cut, so nothing warns")
    }
}
