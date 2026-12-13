// AmpliconPlatformDetectorTests.swift - Each step of the R-PLAT-1 platform rule on its measured feature vectors
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// One test a branch of R-PLAT-1 Q1, fed the feature vectors of SCR rulings/tmp-R-PLAT-1/measure.tsv, then the
/// header checks, the contradiction words and the three SRA ONT fixtures read from disk.
final class AmpliconPlatformDetectorTests: XCTestCase {

    private func evidence(
        records: Int = 20_000, layout: AmpliconReadLayout = .single, tag: Bool = false, casava: Bool = false,
        symbols: Int, maxPhred: Int, overQ42: Double = 0, over650: Double = 0, longest: Int, placeholder: Bool = false
    ) -> AmpliconPlatformEvidence {
        var evidence = AmpliconPlatformEvidence()
        evidence.recordsRead = records
        evidence.layout = layout
        evidence.hasONTHeaderTag = tag
        evidence.hasCASAVAHeader = casava
        evidence.distinctQualitySymbols = symbols
        evidence.maxPhred = maxPhred
        evidence.readsOverQ42 = Int((overQ42 * Double(records)).rounded())
        evidence.longReads = Int((over650 * Double(records)).rounded())
        evidence.longestRead = longest
        evidence.placeholderScores = placeholder
        return evidence
    }

    private func decide(_ evidence: AmpliconPlatformEvidence) -> String {
        let (platform, rule) = AmpliconPlatformDetection.decide(evidence)
        return "\(platform?.rawValue ?? "unknown") \(rule.rawValue)"
    }

    // MARK: - One test a branch (measure.tsv rows)

    func testStep1AnONTHeaderTagIsOntEvenWithHACScores() {
        // sim5_set3a_ont_artic41_hac: 41 symbols, no score over Q42.
        XCTAssertEqual(decide(evidence(tag: true, symbols: 41, maxPhred: 42, over650: 0.0295, longest: 1083)), "ont header-tag")
    }

    func testStep2PairsAreIllumina() {
        // SRR42166022_pair: 4 binned symbols.
        XCTAssertEqual(decide(evidence(records: 40_000, layout: .splitPaired, symbols: 4, maxPhred: 37, longest: 251)),
                       "illumina paired")
        XCTAssertEqual(decide(evidence(layout: .interleaved, casava: true, symbols: 30, maxPhred: 41, longest: 150)),
                       "illumina paired")
    }

    func testStep3ACASAVANameIsIllumina() {
        // sim2_set1c_R1_only: one file of 300-base reads.
        XCTAssertEqual(decide(evidence(casava: true, symbols: 31, maxPhred: 41, longest: 300)), "illumina casava-header")
    }

    func testStep4TheQualityAlphabetCallsTheSRAOntRunsOnt() {
        // ERR10745611_ena, ERR16055095_ena, ERR18261395_ena: no tags, the old rule's Illumina.
        XCTAssertEqual(decide(evidence(symbols: 67, maxPhred: 90, overQ42: 0.5569, over650: 0.0126, longest: 1960)),
                       "ont quality-alphabet")
        XCTAssertEqual(decide(evidence(symbols: 50, maxPhred: 50, overQ42: 0.9097, over650: 0.0284, longest: 1565)),
                       "ont quality-alphabet")
        XCTAssertEqual(decide(evidence(symbols: 50, maxPhred: 50, overQ42: 0.9934, over650: 0.1193, longest: 2323)),
                       "ont quality-alphabet")
    }

    func testStep5LongReadsCallUntaggedHACReadsOnt() {
        // sim5_set3b_ont_artic1200_hac untagged: 40 symbols up to Q41 fail step 4.
        XCTAssertEqual(decide(evidence(symbols: 40, maxPhred: 41, over650: 0.98, longest: 2532)), "ont long-reads")
        // One read over 650 bases in 1,000 is 0.1%, the line.
        XCTAssertEqual(decide(evidence(records: 1000, symbols: 30, maxPhred: 32, over650: 0.001, longest: 700)), "ont long-reads")
    }

    func testStep6ShortSingleReadsAreIllumina() {
        // SRR42166022_R1_only: SRA names, 4 symbols, 251 bases.
        XCTAssertEqual(decide(evidence(symbols: 4, maxPhred: 37, longest: 251)), "illumina short-reads")
        XCTAssertEqual(decide(evidence(records: 0, symbols: 0, maxPhred: 0, longest: 0)), "illumina short-reads",
                       "an empty file gives an empty child")
    }

    func testMergedPairsAndShortUntaggedONTAreUnknown() {
        // merged_bbmerge writes Q46 in every read with 13 symbols, so "a score over Q42" alone would call it ONT.
        XCTAssertEqual(decide(evidence(records: 7855, symbols: 13, maxPhred: 46, overQ42: 1.0, longest: 478)), "unknown none")
        // merged_vsearch_default, a3_cc.
        XCTAssertEqual(decide(evidence(symbols: 10, maxPhred: 41, longest: 486)), "unknown none")
        // sim2_set7c_ont_overlap untagged: 556 bases at most, 30 symbols.
        XCTAssertEqual(decide(evidence(symbols: 30, maxPhred: 32, longest: 556)), "unknown none")
    }

    func testPlaceholderScoresNeverCallOnt() {
        XCTAssertEqual(decide(evidence(symbols: 60, maxPhred: 60, overQ42: 1.0, longest: 400, placeholder: true)),
                       "unknown none")
    }

    // MARK: - Header checks

    func testCASAVANamesAreReadAsTheRuleWritesThem() {
        XCTAssertTrue(AmpliconPlatformDetector.isCASAVA("A00123:8:H7KJ2DSXY:1:1101:10004:1000 1:N:0:ACGT"))
        XCTAssertTrue(AmpliconPlatformDetector.isCASAVA("M01234:12:000000000-ABCDE:1:1101:15589:1331/1"))
        XCTAssertTrue(AmpliconPlatformDetector.isCASAVA("M01234:12:000000000-ABCDE:1:1101:15589:1331"))
        XCTAssertFalse(AmpliconPlatformDetector.isCASAVA("SRR42166022.1 1 length=251"))
        XCTAssertFalse(AmpliconPlatformDetector.isCASAVA("ERR10745611.1 4b8791e5-22af-4e29-892e-532facbdf091"))
        XCTAssertFalse(AmpliconPlatformDetector.isCASAVA("A00123:8:H7KJ2DSXY:1:1101:10004:1000:ACGTACGT 1:N:0"),
                       "an eighth field is no CASAVA name")
        XCTAssertFalse(AmpliconPlatformDetector.isCASAVA("A00123:x:H7KJ2DSXY:1:1101:10004:1000"))
    }

    func testONTRunFieldsAreFoundInAnyPosition() {
        XCTAssertTrue(AmpliconPlatformDetector.hasONTTag("4b8791e5 runid=abc read=1 ch=12 start_time=2024-01-01"))
        XCTAssertTrue(AmpliconPlatformDetector.hasONTTag("read1 basecall_model_version_id=dna_r10.4.1_e8.2_400bps_sup"))
        XCTAssertTrue(AmpliconPlatformDetector.hasONTTag("read1 parent_read_id=4b8791e5"))
        XCTAssertFalse(AmpliconPlatformDetector.hasONTTag("ERR10745611.1 4b8791e5-22af-4e29-892e-532facbdf091"))
        XCTAssertFalse(AmpliconPlatformDetector.hasONTTag("branch=1"), "ch= needs the space before it")
    }

    // MARK: - Contradictions (R-PLAT-1 item 3)

    func testOnlyHardEvidenceContradictsAGivenPlatform() {
        let longReads = AmpliconPlatformDetection(evidence: evidence(records: 1000, symbols: 30, maxPhred: 32,
                                                                     over650: 0.001, longest: 700))
        XCTAssertEqual(longReads.contradiction(of: .illumina),
                       "The reads were given as Illumina (--platform illumina), but 1 of the first 1,000 is over 650 "
                           + "bases, longer than an Illumina read or merged pair. Run again with --platform ont.")
        XCTAssertNil(longReads.contradiction(of: .ont))
        var sharedHeader = evidence(layout: .interleaved, tag: true, symbols: 26, maxPhred: 27, longest: 489)
        sharedHeader.matesShareHeader = true
        XCTAssertNil(AmpliconPlatformDetection(evidence: sharedHeader).contradiction(of: .ont),
                     "a repeated ID is no proof of pairs, so the unit pass gives its own words")
        let tagged = AmpliconPlatformDetection(evidence: evidence(tag: true, symbols: 41, maxPhred: 42, longest: 600))
        XCTAssertNil(tagged.contradiction(of: .illumina), "a header tag is soft evidence and the given platform runs")
    }

    // MARK: - The fixtures read from disk

    func testTheThreeSRAOntRunsReadFromDiskAreOntByTheirScores() throws {
        for run in AmpliconPlatformRuleServiceTests.sraOntRuns {
            let detection = try AmpliconPlatformDetector.detect(.single(AmpliconFixtures.url("platform/\(run).fastq")))
            XCTAssertEqual(detection.platform, .ont, run)
            XCTAssertEqual(detection.rule, .qualityAlphabet, run)
            XCTAssertEqual(detection.evidence.layout, .single, run)
            XCTAssertFalse(detection.evidence.hasONTHeaderTag, run)
            XCTAssertGreaterThanOrEqual(detection.evidence.distinctQualitySymbols, 48, run)
        }
    }

    func testOnlyTheFirstRecordsAreRead() throws {
        let detection = try AmpliconPlatformDetector.detect(.single(AmpliconFixtures.url("platform/ERR18261395.fastq")),
                                                            sampleRecords: 10)
        XCTAssertEqual(detection.evidence.recordsRead, 10)
    }
}
