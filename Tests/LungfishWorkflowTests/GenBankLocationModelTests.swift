// GenBankLocationModelTests.swift - the test inventory of docs/formats/genbank-locations.md
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// The inventory of the GenBank location model (`docs/formats/genbank-locations.md`, backlog rows
/// GENBANK-LOCATION-MODEL and CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX).
///
/// Each `testCase` holds a case of the STR-LANDING list that is wrong at the base. It sits under `XCTExpectFailure`,
/// whose message names the lane that fixes it, so the class passes until that lane lands. That lane deletes the
/// `XCTExpectFailure` line and the case becomes a plain assert. A lane that fixes a case and keeps the line fails
/// the class, since the expected failure is not recorded.
///
/// Each `testPin` holds a result the base gives right that rounds 3 and 4 of lane STR broke: GFF3 row order, the
/// phases of an unwrapped CDS, tied-block geometry in the database, and `join(complement(a),complement(b))`. No lane
/// moves a pin.
///
/// The class is in LungfishWorkflowTests because the BED12 import (`NativeBundleBuilder.convertGenBankToBED`) is in
/// LungfishWorkflow. The reader, the extractor, the translation and the GFF3 writer are reached from here as well.
/// Expected bases follow the INSDC reading: `complement(X)` reverses the parts of X and turns each one, and `join`
/// and `order` keep the written order. Each value was worked by hand and checked by a script.
final class GenBankLocationModelTests: XCTestCase {
    /// Lane STR's 20-base circular record: 1..6 is TTTCAT and 15..20 is TTACCA.
    private static let circular = "TTTCATGGGGGGGGTTACCA"
    /// A 30-base linear record whose short parts differ from their reverse complements.
    private static let linear = "ACGGATCCTTAGCATGCAAGTCCGATTGCA"

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-location-model-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - X1-2: extraction

    /// STR-LANDING 1 (the app's Copy as FASTA): `complement(join(16..20,1..5))` turned reads RC(1..5) then RC(16..20).
    /// The request is the one Copy as FASTA builds, which turns a minus mRNA and joins its parts.
    func testCase1ATurnedMinusJoinAcrossTheOriginReadsFivePrimeToThreePrime() throws {
        let feature = try readFeature("complement(join(16..20,1..5))", circular: true)
        XCTAssertEqual(copyAsFASTA(feature, from: Self.circular), "TGAAATGGTA")
    }

    /// GENBANK-ASCENDING-COMPLEMENT-JOIN-READ-AS-COMPLEMENT-JOIN (X1-1 report, line 68): the ascending
    /// `join(complement(2..5),complement(15..18))` reads RC(2..5) then RC(15..18), the form of a trans-spliced minus
    /// gene. The base read it as `complement(join(2..5,15..18))`, RC(15..18) then RC(2..5).
    func testAnAscendingJoinOfComplementedPartsReadsInItsWrittenOrder() throws {
        let feature = try readFeature("join(complement(2..5),complement(15..18))", circular: true)
        XCTAssertEqual(copyAsFASTA(feature, from: Self.circular), "TGAAGTAA")
        XCTAssertEqual(extract(feature, from: Self.circular, reverseComplement: false, concatenate: true), "TTACTTCA")
    }

    /// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX as the row gives it: a feature from 4,990 to 10 on a 5,000 bp circular
    /// record, with 5 bases of flank each side and Concatenate Exons off, is the 31 bases 4985..5000 then 1..15.
    func testTheSpanAndFlanksOfAFeatureFrom4990To10AreItsThirtyOneBasesAcrossTheOrigin() {
        let feature = Self.wrapFeature("join(4990..5000,1..10)", strand: .forward)
        XCTAssertEqual(
            extract(feature, from: Self.longCircle, reverseComplement: false, concatenate: false, flanks: 5, circular: true),
            "CCCCC" + "TTGCATTGCAT" + "ACGTACGTAC" + "GGGGG"
        )
    }

    /// The same span on the minus strand, turned, with a 5' flank of 5 and a 3' flank of 2: the 5' flank is 11..15,
    /// beside the 5' end at 10, and the 3' flank is 4988..4989. The bases are the reverse complement of
    /// CC, 4990..5000, 1..10, GGGGG.
    func testATurnedMinusSpanAcrossTheOriginTakesEachFlankOnItsOwnSide() throws {
        let feature = Self.wrapFeature("complement(join(4990..5000,1..10))", strand: .reverse)
        let request = ExtractionRequest(
            source: .annotation(feature), flank5Prime: 5, flank3Prime: 2, reverseComplement: true, concatenateExons: false
        )
        let result = try SequenceExtractor.extract(
            request: Self.circularRequest(request),
            sequenceProvider: { _, start, end in Self.bases(Self.longCircle, start, end) },
            chromosomeLength: Self.longCircle.count
        )
        XCTAssertEqual(result.nucleotideSequence, "CCCCC" + "GTACGTACGT" + "ATGCAATGCAA" + "GG")
    }

    /// STR-LANDING 1, the other output: `join(complement(15..18),complement(2..5))` is the feature
    /// `complement(join(2..5,15..18))`, so its unturned bases are 2..5 then 15..18, the reverse complement of the
    /// turned GTAATGAA (the check Codex asked for in round 2).
    func testCase1TheUnturnedBasesOfAJoinOfComplementedPartsAreTheReverseComplementOfTheTurned() throws {
        let feature = try readFeature("join(complement(15..18),complement(2..5))", circular: true)
        XCTAssertEqual(extract(feature, from: Self.circular, reverseComplement: true, concatenate: true), "GTAATGAA")
        XCTAssertEqual(extract(feature, from: Self.circular, reverseComplement: false, concatenate: true), "TTCATTAC")
    }

    /// STR-LANDING 3, the span: with Concatenate Exons off, `join(16..20,1..5)` on a circle is the ten bases 16..20
    /// then 1..5, not the box 1..20.
    func testCase3TheSpanAcrossTheOriginIsItsTenBasesNotTheLinearBox() throws {
        let feature = try readFeature("join(16..20,1..5)", circular: true)
        XCTAssertEqual(
            extract(feature, from: Self.circular, reverseComplement: false, concatenate: false, circular: true),
            "TACCATTTCA"
        )
    }

    /// STR-LANDING 3, the flanks: two bases each side of `join(16..20,1..5)` on a circle are 14..15 and 6..7.
    func testCase3TheFlanksAcrossTheOriginAreTheBasesBesideTheParts() throws {
        let feature = try readFeature("join(16..20,1..5)", circular: true)
        XCTAssertEqual(
            extract(feature, from: Self.circular, reverseComplement: false, concatenate: true, flanks: 2, circular: true),
            "GT" + "TACCATTTCA" + "TG"
        )
    }

    /// STR-LANDING 5: the mixed-strand `join(complement(2..4),7..9)` reads RC(2..4) then 7..9.
    func testCase5AMixedStrandJoinTurnsEachMinusPart() throws {
        let feature = try readFeature("join(complement(2..4),7..9)", circular: false)
        XCTAssertEqual(feature.intervals.map(\.strand), [.reverse, .forward])
        XCTAssertEqual(extract(feature, from: Self.linear, reverseComplement: false, concatenate: true), "CCGCCT")
    }

    /// The header of a span across the origin names its two pieces, 16..20 and 1..5.
    func testTheHeaderOfASpanAcrossTheOriginNamesItsTwoPieces() throws {
        let feature = try readFeature("join(16..20,1..5)", circular: true)
        let request = ExtractionRequest(source: .annotation(feature), concatenateExons: false)
        let result = try SequenceExtractor.extract(
            request: Self.circularRequest(request),
            sequenceProvider: { _, start, end in Self.bases(Self.circular, start, end) },
            chromosomeLength: Self.circular.count
        )
        XCTAssertEqual(result.fastaHeader, "part [CIRC:16-20 and CIRC:1-5 across the origin, 1-based] [mRNA] [strand: +] [10 bp]")
        XCTAssertEqual([result.effectiveStart, result.effectiveEnd], [15, 5])
    }

    /// LungfishCore names the reader's location qualifier by the same key, since the reading order depends on it.
    func testTheReadingOrderUsesTheReadersLocationKey() {
        XCTAssertEqual(SequenceAnnotation.rawGenBankLocationQualifierKey, GenBankReader.rawLocationQualifierKey)
    }

    // MARK: - X1-3: translation and the protein header

    /// STR-LANDING 2, the translation: the minus CDS `complement(join(15..20,1..6))` with `/codon_start=2` reads RC(1..6)
    /// then RC(15..20), ATGAAATGGTAA, and skips one base: TGA AAT GGT, `*NG`. The annotation is built as the reader
    /// stores it once X1-4 lands, with the phase on 1..6, so this case waits on X1-3 only.
    func testCase2AMinusCDSAcrossTheOriginTranslatesFromItsFivePrimePart() {
        let cds = SequenceAnnotation(
            type: .cds, name: "wrapCDS", chromosome: "CIRC",
            intervals: [
                AnnotationInterval(start: 14, end: 20, strand: .reverse),
                AnnotationInterval(start: 0, end: 6, phase: 1, strand: .reverse),
            ],
            strand: .reverse,
            qualifiers: [
                GenBankReader.rawLocationQualifierKey: AnnotationQualifier("complement(join(15..20,1..6))"),
                "codon_start": AnnotationQualifier("2"),
            ]
        )
        XCTAssertEqual(translate(cds, from: Self.circular), "*NG")
    }

    /// STR-LANDING 9: the protein of a plus CDS follows the CDS whichever way its bases were turned, so its header
    /// does not say `[reverse complement]`.
    func testCase9TheProteinOfATurnedPlusCDSSaysNoReverseComplement() throws {
        let cds = SequenceAnnotation(type: .cds, name: "plusCDS", chromosome: "LIN", start: 0, end: 30, strand: .forward)
        let result = try SequenceExtractor.extract(
            request: ExtractionRequest(source: .annotation(cds), reverseComplement: true),
            sequenceProvider: { _, start, end in Self.bases(Self.linear, start, end) },
            chromosomeLength: Self.linear.count
        )
        let header = String(try XCTUnwrap(SequenceExtractor.formatProteinFASTA(result)?.split(separator: "\n").first))
        XCTAssertTrue(header.hasSuffix("[protein]"), header)
        XCTAssertFalse(header.contains("[reverse complement]"), header)
    }

    /// The ascending `join(complement(2..5),complement(15..18))` translates in its written order, RC(2..5) then RC(15..18),
    /// TGAAGTAA: TGA AGT, `*S`. The base sorted the parts descending and gave `VM` (X1-3 review SF3).
    func testAnAscendingJoinOfComplementedPartsTranslatesInItsWrittenOrder() throws {
        let cds = try readFeature(
            "join(complement(2..5),complement(15..18))", key: "CDS", qualifiers: ["/codon_start=1"], circular: true
        )
        XCTAssertEqual(translate(cds, from: Self.circular), "*S")
    }

    /// STR-LANDING 5, the translation (TRANSLATE-MIXED-STRAND-CDS): the CDS `join(complement(2..4),7..9)` reads
    /// RC(2..4) then 7..9, CCG CCT, the bases case 5 extracts, so its protein is `PP`. The base read 2..4 unturned,
    /// CGG CCT, `RP`.
    func testCase5AMixedStrandCDSTranslatesEachPartOnItsOwnStrand() throws {
        let cds = try readFeature(
            "join(complement(2..4),7..9)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false
        )
        XCTAssertEqual(cds.intervals.map(\.strand), [.reverse, .forward])
        XCTAssertEqual(translate(cds, from: Self.linear), "PP")
    }

    /// TRANSLATE-MIXED-STRAND-CDS, the loss on a turned part: a read that starts at base 3 cuts the low end of
    /// complement(2..4), which is that part's 3' end. That is a hole before 7..9, so there is no protein. The base
    /// took the cut as a 5' loss, moved the frame and gave `P`.
    func testCase5AMixedStrandCDSCutAtTheTurnedPartsLowEndHasNoProtein() throws {
        let cds = try readFeature(
            "join(complement(2..4),7..9)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false
        )
        let result = TranslationEngine.translateCDS(annotation: cds, segmentProvider: { start, end in
            let from = max(start, 2)
            guard from < end else { return nil }
            return Self.bases(Self.linear, from, end).map { TranslationEngine.SegmentRead(start: from, sequence: $0) }
        })
        XCTAssertNil(result?.protein)
    }

    /// TRANSLATE-MIXED-STRAND-CDS, the frame: `/codon_start=2` sits on complement(2..4), the first part in reading
    /// order, so the read skips one base of CCG CCT and gives CGC, `R`. The base read CGG CCT and gave GGC, `G`.
    func testCase5AMixedStrandCDSKeepsTheFirstPartsPhase() throws {
        let cds = try readFeature(
            "join(complement(2..4),7..9)", key: "CDS", qualifiers: ["/codon_start=2"], circular: false
        )
        XCTAssertEqual(cds.intervals.map(\.phase), [1, nil])
        XCTAssertEqual(translate(cds, from: Self.linear), "R")
    }

    // MARK: - X1-4: the reader

    /// STR-LANDING 2, the reader: `/codon_start` goes on 1..6, the 5' part of `complement(join(15..20,1..6))`.
    func testCase2CodonStartLandsOnTheFivePrimePartOfAMinusCDSAcrossTheOrigin() throws {
        let cds = try readFeature(
            "complement(join(15..20,1..6))", key: "CDS", qualifiers: ["/codon_start=2"], circular: true
        )
        XCTAssertEqual(cds.intervals.map(\.start), [14, 0])
        XCTAssertEqual(cds.intervals.map(\.phase), [nil, 1])
    }

    /// A mixed-strand join keeps each part's strand, and `/codon_start` goes on its first part in reading order,
    /// `complement(12..14)` of `join(complement(12..14),2..4)`, not on the part with the lowest start.
    func testAMixedStrandCDSKeepsEachPartsStrandAndPutsCodonStartOnItsFirstPart() throws {
        let cds = try readFeature(
            "join(complement(12..14),2..4)", key: "CDS", qualifiers: ["/codon_start=2"], circular: false
        )
        XCTAssertEqual(cds.strand, .unknown)
        XCTAssertEqual(cds.intervals.map(\.strand), [.reverse, .forward])
        XCTAssertEqual(cds.intervals.map(\.start), [11, 1])
        XCTAssertEqual(cds.intervals.map(\.phase), [1, nil])
    }

    /// STR-LANDING 4: `join(complement(join(2..4,7..9)),12..14)` reads RC(7..9), RC(2..4), then 12..14, and the
    /// reader stores a complemented group inside a join in that reading order.
    func testCase4ANestedComplementedJoinIsStoredInReadingOrder() throws {
        let feature = try readFeature("join(complement(join(2..4,7..9)),12..14)", circular: false)
        XCTAssertEqual(feature.intervals.map(\.strand), [.reverse, .reverse, .forward])
        XCTAssertEqual(feature.intervals.map(\.start), [6, 1, 11])
    }

    /// STR-LANDING 6: `order()` takes the rule of `join`.
    func testCase6OrderTakesTheRuleOfJoin() throws {
        let feature = try readFeature("order(complement(join(2..4,7..9)),12..14)", circular: false)
        XCTAssertEqual(feature.intervals.map(\.start), [6, 1, 11])
    }

    // MARK: - X1-4: spans across the origin, read or refused with words, never a trap

    /// The words of the reader's refusal of a span that ends before it starts on a linear record.
    private static func reversedWords(_ location: String) -> String {
        "The location \(location) ends before it starts, which only a circular record allows. "
            + "If the molecule is circular, mark its LOCUS line circular."
    }

    /// GENBANK-REVERSED-SPAN-TRAPS: on a circular record the span `16..5` is the join across the origin, 16..20 then
    /// 1..5. The parser call with the circular length comes first. The base does not take that argument, so it fails
    /// to compile this class and never reaches its trap.
    func testAReversedSpanOnACircularRecordIsTheJoinAcrossTheOrigin() throws {
        let (parts, strand) = try GenBankReader.parseLocation("16..5", lineNumber: 1, circularLength: 20)
        XCTAssertEqual(parts.map(Self.describe), ["15..20 phase -", "0..5 phase -"])
        XCTAssertEqual(strand, .forward)
        XCTAssertThrowsError(try GenBankReader.parseLocation("25..5", lineNumber: 1, circularLength: 20))

        let feature = try readFeature("complement(16..5)", circular: true)
        XCTAssertEqual(feature.strand, .reverse)
        XCTAssertEqual(feature.intervals.map(Self.describe), ["15..20 phase -", "0..5 phase -"])
    }

    /// GENBANK-REVERSED-SPAN-TRAPS: on a linear record the span `16..5` is refused with words, and the feature is left
    /// out of a recovering read.
    func testAReversedSpanOnALinearRecordIsRefusedWithWords() throws {
        XCTAssertThrowsError(try GenBankReader.parseLocation("16..5", lineNumber: 1, circularLength: nil)) {
            XCTAssertEqual($0.localizedDescription, Self.reversedWords("16..5"))
        }
        let read = try readRecovering("16..5", key: "gene", circular: false)
        XCTAssertEqual(read.features.count, 0)
        XCTAssertEqual(read.warnings.map(\.message), ["Left out this gene. " + Self.reversedWords("16..5")])
        XCTAssertEqual(read.warnings.map(\.featureType), ["gene"])
    }

    /// GENBANK-SITE-ACROSS-ORIGIN-TRAPS: the site `20^1` between the last and the first base of the 20-base circle is
    /// read across the origin. The reader stores a site `x^y` as the span x..y, so here 20..20 then 1..1. A linear
    /// record refuses it with words. The parser calls come first, as above, so the base fails to compile, not trap.
    func testASiteAcrossTheOriginIsReadOnACircularRecordAndRefusedOnALinearOne() throws {
        let (parts, _) = try GenBankReader.parseLocation("20^1", lineNumber: 1, circularLength: 20)
        XCTAssertEqual(parts.map(Self.describe), ["19..20 phase -", "0..1 phase -"])
        XCTAssertThrowsError(try GenBankReader.parseLocation("20^1", lineNumber: 1, circularLength: nil)) {
            XCTAssertEqual($0.localizedDescription, Self.reversedWords("20^1"))
        }

        let feature = try readFeature("20^1", key: "misc_feature", circular: true)
        XCTAssertEqual(feature.intervals.map(Self.describe), ["19..20 phase -", "0..1 phase -"])
        let read = try readRecovering("20^1", key: "misc_feature", circular: false)
        XCTAssertEqual(read.features.count, 0)
        XCTAssertEqual(read.warnings.map(\.message), ["Left out this misc_feature. " + Self.reversedWords("20^1")])
    }

    /// GENBANK-REMOTE-PART-READ-AS-LOCAL: the part `AB123456.1:1..5` lies in another record. The reader refuses it
    /// with words and leaves the CDS out, where the base read it as bases 1..5 of this record with no word.
    func testAPartInAnotherRecordIsRefusedWithWordsNotReadAsLocalBases() throws {
        let words = "The location AB123456.1:1..5 names bases in another record (AB123456.1), which LGE does not read."
        XCTAssertThrowsError(try GenBankReader.parseLocation("join(AB123456.1:1..5,7..9)", lineNumber: 1)) {
            XCTAssertEqual($0.localizedDescription, words)
        }
        let read = try readRecovering("join(AB123456.1:1..5,7..9)", key: "CDS", circular: false)
        XCTAssertEqual(read.features.count, 0)
        XCTAssertEqual(read.warnings.map(\.message), ["Left out this CDS. " + words])
        XCTAssertEqual(read.warnings.map(\.featureType), ["CDS"])
    }

    /// Review SF2: a position below 1 is refused with words. Before the guard, `0..5` and `0` built a part that starts
    /// at -1, which trips the precondition in `AnnotationInterval` and ends the process.
    func testAPositionBelowOneIsRefusedWithWordsNotATrap() throws {
        XCTAssertThrowsError(try GenBankReader.parseLocation("0..5", lineNumber: 1)) {
            XCTAssertEqual($0.localizedDescription, "Invalid GenBank location: 0..5")
        }
        XCTAssertThrowsError(try GenBankReader.parseLocation("0", lineNumber: 1)) {
            XCTAssertEqual($0.localizedDescription, "Invalid GenBank location: 0")
        }
    }

    /// The strict read that convert, download and open use stops with the refusal's words, never a trap.
    func testAStrictReadStopsWithTheRefusalsWordsNotATrap() throws {
        let reversed = try writeRecord("16..5", key: "gene", circular: false)
        XCTAssertThrowsError(try GenBankReader(url: reversed).readAllSync()) {
            XCTAssertEqual($0.localizedDescription, Self.reversedWords("16..5"))
        }
        let remote = try writeRecord("join(AB123456.1:1..5,7..9)", key: "CDS", circular: false)
        XCTAssertThrowsError(try GenBankReader(url: remote).readAllSync()) {
            XCTAssertEqual($0.localizedDescription,
                "The location AB123456.1:1..5 names bases in another record (AB123456.1), which LGE does not read.")
        }
    }

    // MARK: - X1-5: the GFF3 writer and the annotation database

    /// STR-LANDING 7: the GFF3 rows of the minus CDS `complement(join(16..20,1..6))` with `/codon_start=2`, in stored
    /// order. In reading order 1..6 comes first with phase 1, then 16..20 with phase (1 - 6) mod 3 = 1.
    @MainActor
    func testCase7TheGFF3PhasesOfAMinusCDSAcrossTheOriginFollowItsReadingOrder() async throws {
        let cds = try readFeature(
            "complement(join(16..20,1..6))", key: "CDS", qualifiers: ["/codon_start=2"], circular: true
        )
        let rows = try await gff3Rows(cds)
        XCTAssertEqual(rows.map(\.span), ["16..20", "1..6"])
        XCTAssertEqual(rows.map(\.phase), ["1", "1"])
    }

    /// STR-LANDING 8: the BED12 row of `complement(join(15..20,1..6))` keeps ascending blocks, as BED12 asks, and the
    /// annotation built from that row has its parts in the order the reader stores them, with the phase on 1..6.
    @MainActor
    func testCase8TheDatabaseRowOfAMinusCDSAcrossTheOriginReloadsInStoredOrder() async throws {
        let url = try writeRecord(
            "complement(join(15..20,1..6))", key: "CDS", qualifiers: ["/codon_start=2"], circular: true
        )
        let fields = try await bedFields(of: url)
        XCTAssertEqual(fields[10...11], ["6,6,", "0,14,"])
        let reloaded = record(from: fields).toAnnotation()
        XCTAssertEqual(reloaded.intervals.map(Self.describe), ["14..20 phase -", "0..6 phase 1"])
    }

    /// STR-LANDING 1 on a bundle (X1-2 review R1): the database row of `complement(join(16..20,1..5))` reloads in
    /// stored order, so Copy as FASTA reads RC(1..5) then RC(16..20), as on the record read from GenBank.
    @MainActor
    func testCase1OnABundleTheReloadedMinusJoinAcrossTheOriginReadsFivePrimeToThreePrime() async throws {
        let url = try writeRecord("complement(join(16..20,1..5))", circular: true)
        let reloaded = record(from: try await bedFields(of: url)).toAnnotation()
        XCTAssertEqual(copyAsFASTA(reloaded, from: Self.circular), "TGAAATGGTA")
    }

    /// GFF3-WRITER-LF-RAW-ATTRIBUTES: a GenBank record with a CDS converts to GFF3, as `lungfish-cli convert` writes it,
    /// with none of Lungfish's own `_lf_` keys in column 9. The GenBank writer already leaves them out.
    @MainActor
    func testAGFF3ConvertOfAGenBankCDSWritesNoInternalKey() async throws {
        let url = try writeRecord("join(2..5,8..14)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        XCTAssertNotNil(record.annotations.first { $0.type == .cds }?.qualifiers[GenBankReader.rawLocationQualifierKey])
        let gff3 = folder.appendingPathComponent("convert.gff3")
        try await GFF3Writer.write(record.annotations, to: gff3)
        let attributeColumns = try String(contentsOf: gff3, encoding: .utf8).split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .compactMap { $0.split(separator: "\t", omittingEmptySubsequences: false).dropFirst(8).first.map(String.init) }
        XCTAssertFalse(attributeColumns.isEmpty)
        XCTAssertEqual(attributeColumns.filter { $0.contains("_lf_") }, [])
    }

    /// BUNDLE-RELOAD-MIXED-STRAND-PARTS-ONE-STRAND (X1-3 review R5): the database row of the mixed-strand CDS
    /// `join(complement(2..4),7..9)` reloads each part on its own strand, so it translates RC(2..4) CCG then 7..9 CCT,
    /// PP, as the record read from GenBank does.
    @MainActor
    func testAReloadedMixedStrandCDSKeepsEachPartsStrand() async throws {
        let url = try writeRecord("join(complement(2..4),7..9)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false)
        let reloaded = record(from: try await bedFields(of: url)).toAnnotation()
        XCTAssertEqual(reloaded.intervals.map(\.strand), [.reverse, .forward])
        XCTAssertEqual(translate(reloaded, from: Self.linear), "PP")
    }

    /// X1-5 review B1: the database leaf writes the GFF3 that a bundle merge builds the merged bundle from, so every row
    /// keeps its location text there when read back. `MHCReferenceRecordCatalog` finds a complete CDS only by that text,
    /// so without it every record of a merged MHC reference reads "incomplete".
    @MainActor
    func testTheDatabaseLeafKeepsTheGenBankLocationTextForAMerge() async throws {
        let url = try writeRecord("join(2..5,8..14)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false)
        let bed = folder.appendingPathComponent("leaf.bed")
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: url, to: bed)
        let databaseURL = folder.appendingPathComponent("leaf.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL)
        let gff3 = folder.appendingPathComponent("leaf.gff3")
        try AnnotationDatabaseGFFExporter.export(database: try AnnotationDatabase(url: databaseURL), to: gff3)
        let key = GenBankReader.rawLocationQualifierKey + "="
        var locations: [String?] = []
        for line in try String(contentsOf: gff3, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 9 else { continue }
            let pair = columns[8].split(separator: ";").first { $0.hasPrefix(key) }
            locations.append(pair.flatMap { String($0.dropFirst(key.count)).removingPercentEncoding })
        }
        XCTAssertFalse(locations.isEmpty)
        XCTAssertEqual(locations, Array(repeating: "join(2..5,8..14)", count: locations.count))
    }

    /// X1-5 review B2: the database row of the wrapped span `16..5` on a circular record covers the whole record, and
    /// its text parses only with the record's length. It reloads in written order, 16..20 then 1..5, with the phase of
    /// `/codon_start=2` on 16..20, so Copy as FASTA reads TACCA then TTTCA.
    @MainActor
    func testTheDatabaseRowOfAWrappedSpanReloadsInStoredOrder() async throws {
        let url = try writeRecord("16..5", key: "CDS", qualifiers: ["/codon_start=2"], circular: true)
        let reloaded = record(from: try await bedFields(of: url)).toAnnotation()
        XCTAssertEqual(reloaded.intervals.map(\.start), [15, 0])
        XCTAssertEqual(reloaded.readingOrderIntervals.map(\.start), [15, 0])
        XCTAssertEqual(reloaded.readingOrderIntervals.first?.phase, 1)
        XCTAssertEqual(copyAsFASTA(reloaded, from: Self.circular), "TACCATTTCA")
    }

    /// X1-5 review SF1: a mixed-strand CDS writes each GFF3 row with its own part's strand, as the format page's GFF3
    /// writer section asks, so another tool can read the phases by it.
    @MainActor
    func testAMixedStrandCDSWritesEachRowOnItsPartsStrand() async throws {
        let url = try writeRecord("join(complement(2..4),7..9)", key: "CDS", qualifiers: ["/codon_start=1"], circular: false)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        let gff3 = folder.appendingPathComponent("mixed.gff3")
        try await GFF3Writer.write(record.annotations, to: gff3)
        var strands: [String] = []
        for line in try String(contentsOf: gff3, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            if columns.count >= 9, columns[2] == "CDS" { strands.append(String(columns[6])) }
        }
        XCTAssertEqual(strands, ["-", "+"])
    }

    /// BED12-OVERLAP-NUDGE-TRAPS: a part inside an earlier sorted part nudged to the earlier part's end ended before it
    /// started, and `AnnotationInterval` stopped the import. Such a part adds no base, so it leaves no block, and a
    /// later part starts where the blocks before it end. Both GenBank importers take their blocks from this function.
    func testAPartInsideAnEarlierPartLeavesNoBlockAndNoTrap() {
        func blocks(_ parts: [(Int, Int)]) -> [[Int]] {
            NativeBundleBuilder.bed12Blocks(of: parts.map { AnnotationInterval(start: $0.0, end: $0.1) })
                .map { [$0.start, $0.end] }
        }
        XCTAssertEqual(blocks([(1, 7), (1, 5)]), [[1, 7]], "join(2..7,2..5)")
        XCTAssertEqual(blocks([(0, 100), (49, 60)]), [[0, 100]], "order(1..100,50..60)")
        XCTAssertEqual(blocks([(0, 10), (4, 8), (5, 20)]), [[0, 10], [10, 20]], "join(1..10,5..8,6..20)")
        XCTAssertEqual(blocks([(1, 5), (1, 7)]), [[1, 5], [5, 7]], "tied blocks keep their geometry")
    }

    /// The bundle import of `join(2..7,2..5)` writes the one block 2..7 and does not stop.
    @MainActor
    func testTheImportOfAPartInsideAnEarlierPartWritesOneBlock() async throws {
        let fields = try await bedFields(of: try writeRecord("join(2..7,2..5)", circular: false))
        XCTAssertEqual(fields[1...2], ["1", "7"])
        XCTAssertEqual(fields[9...11], ["1", "6,", "0,"])
    }

    // MARK: - Pins: plain passes at the base, moved by no lane

    /// Rounds 3 and 4 of lane STR swapped the first pair. The GFF3 writer keeps the stored order.
    @MainActor
    func testPinGFF3RowsKeepTheStoredOrder() async throws {
        let written = try readFeature("join(complement(15..18),complement(2..5))", circular: true)
        let plusOrder = try readFeature("complement(join(2..5,15..18))", circular: true)
        let writtenRows = try await gff3Rows(written)
        let plusOrderRows = try await gff3Rows(plusOrder)
        XCTAssertEqual(writtenRows.map(\.span), ["15..18", "2..5"])
        XCTAssertEqual(plusOrderRows.map(\.span), ["2..5", "15..18"])
    }

    /// The GFF3 phases of a CDS that does not cross the origin, on either strand.
    @MainActor
    func testPinGFF3PhasesOfAnUnwrappedCDS() async throws {
        let minus = try readFeature(
            "complement(join(2..5,8..14))", key: "CDS", qualifiers: ["/codon_start=2"], circular: false
        )
        let plus = try readFeature("join(2..5,8..14)", key: "CDS", qualifiers: ["/codon_start=3"], circular: false)
        let minusRows = try await gff3Rows(minus)
        let plusRows = try await gff3Rows(plus)
        XCTAssertEqual(minusRows.map { "\($0.span) phase \($0.phase)" }, ["2..5 phase 0", "8..14 phase 1"])
        XCTAssertEqual(plusRows.map { "\($0.span) phase \($0.phase)" }, ["2..5 phase 2", "8..14 phase 1"])
    }

    /// `join(complement(2..5),complement(2..7))` imports as the blocks 2..5 and 6..7. Round 4 reversed the parts
    /// before the import's start sort, which changed this row (Codex round 4).
    @MainActor
    func testPinTiedBlocksKeepTheirDatabaseGeometry() async throws {
        let url = try writeRecord("join(complement(2..5),complement(2..7))", circular: false)
        let fields = try await bedFields(of: url)
        XCTAssertEqual(fields[1...2], ["1", "7"])
        XCTAssertEqual(fields[9...11], ["2", "4,2,", "0,4,"])
        XCTAssertEqual(record(from: fields).toAnnotation().intervals.map(Self.describe), ["1..5 phase -", "5..7 phase -"])
    }

    /// The base reads `join(complement(15..18),complement(2..5))` right: RC(15..18) then RC(2..5), and as a CDS, VM.
    func testPinAJoinOfComplementedPartsReadsInItsWrittenOrder() throws {
        let cds = try readFeature(
            "join(complement(15..18),complement(2..5))", key: "CDS", qualifiers: ["/codon_start=1"], circular: true
        )
        XCTAssertEqual(cds.intervals.map(\.phase), [0, nil])
        XCTAssertEqual(extract(cds, from: Self.circular, reverseComplement: true, concatenate: true), "GTAATGAA")
        XCTAssertEqual(translate(cds, from: Self.circular), "VM")
    }

    /// The database row of `join(complement(15..18),complement(2..5))` still reads RC(15..18) then RC(2..5), as the base
    /// did (X1-2 review B1). Since X1-5 it reloads in the reader's stored order, 15..18 then 2..5, not ascending.
    @MainActor
    func testPinAReloadedJoinOfComplementedPartsReadsInItsWrittenOrder() async throws {
        let url = try writeRecord("join(complement(15..18),complement(2..5))", circular: true)
        let reloaded = record(from: try await bedFields(of: url)).toAnnotation()
        XCTAssertEqual(reloaded.intervals.map(\.start), [14, 1])
        XCTAssertEqual(extract(reloaded, from: Self.circular, reverseComplement: true, concatenate: true), "GTAATGAA")
    }

    /// Lane STR's landed result, read from GenBank: `complement(join(16..20,1..5))` unturned reads the plus strand
    /// across the origin, 16..20 then 1..5.
    func testPinAnUnturnedMinusJoinAcrossTheOriginReadsThePlusStrand() throws {
        let feature = try readFeature("complement(join(16..20,1..5))", circular: true)
        XCTAssertEqual(extract(feature, from: Self.circular, reverseComplement: false, concatenate: true), "TACCATTTCA")
    }

    /// EXTRACT-PLUS-RC-FEATURE-ORIENTATION-TAG (X1-3 item 3): the turned bases of a plus feature are its minus strand,
    /// so the header says `[minus-strand bases]` and not `[feature orientation]`, joined or not.
    func testPinATurnedPlusFeatureSaysItsBasesAreTheMinusStrand() throws {
        let feature = try readFeature("join(2..5,8..14)", circular: false)
        let headers = try [true, false].map { concatenate in
            try SequenceExtractor.extract(
                request: ExtractionRequest(source: .annotation(feature), reverseComplement: true, concatenateExons: concatenate),
                sequenceProvider: { _, start, end in Self.bases(Self.linear, start, end) },
                chromosomeLength: Self.linear.count
            ).fastaHeader
        }
        XCTAssertEqual(headers, [
            "part [LIN:2-14, 1-based] [mRNA] [strand: +] [minus-strand bases] [reverse complement] [exons concatenated] [11 bp]",
            "part [LIN:2-14, 1-based] [mRNA] [strand: +] [minus-strand bases] [reverse complement] [13 bp]",
        ])
    }

    // MARK: - Helpers

    private static func bases(_ sequence: String, _ start: Int, _ end: Int) -> String? {
        guard start >= 0, start <= end, end <= sequence.count else { return nil }
        return String(sequence.dropFirst(start).prefix(end - start))
    }

    private static func describe(_ interval: AnnotationInterval) -> String {
        "\(interval.start)..\(interval.end) phase \(interval.phase.map(String.init) ?? "-")"
    }

    /// A 5,000 bp circular record: 1..10 is ACGTACGTAC, 11..15 GGGGG, 4985..4989 CCCCC and 4990..5000 TTGCATTGCAT.
    private static let longCircle = "ACGTACGTAC" + "GGGGG" + String(repeating: "A", count: 4969) + "CCCCC" + "TTGCATTGCAT"

    /// A feature of `longCircle` from 4,990 to 10, built as the reader stores `location`.
    private static func wrapFeature(_ location: String, strand: Strand) -> SequenceAnnotation {
        SequenceAnnotation(
            type: .gene, name: "wrapGene", chromosome: "CIRC",
            intervals: [
                AnnotationInterval(start: 4989, end: 5000, strand: strand),
                AnnotationInterval(start: 0, end: 10, strand: strand),
            ],
            strand: strand,
            qualifiers: [GenBankReader.rawLocationQualifierKey: AnnotationQualifier(location)]
        )
    }

    /// `request` on a circular record, as the app's Copy as FASTA builds it for a circular bundle.
    private static func circularRequest(_ request: ExtractionRequest) -> ExtractionRequest {
        ExtractionRequest(
            source: request.source, flank5Prime: request.flank5Prime, flank3Prime: request.flank3Prime,
            reverseComplement: request.reverseComplement, concatenateExons: request.concatenateExons, isCircular: true
        )
    }

    /// The bases of the request the app's Copy as FASTA builds (`ViewerViewController.copyAnnotationAsFASTAImpl`).
    private func copyAsFASTA(_ feature: SequenceAnnotation, from sequence: String) -> String? {
        try? SequenceExtractor.extract(
            request: Self.circularRequest(ExtractionRequest.defaultAnnotationRequest(for: feature)),
            sequenceProvider: { _, start, end in Self.bases(sequence, start, end) },
            chromosomeLength: sequence.count
        ).nucleotideSequence
    }

    private func extract(
        _ feature: SequenceAnnotation, from sequence: String, reverseComplement: Bool, concatenate: Bool, flanks: Int = 0,
        circular: Bool = false
    ) -> String? {
        let request = ExtractionRequest(
            source: .annotation(feature), flank5Prime: flanks, flank3Prime: flanks,
            reverseComplement: reverseComplement, concatenateExons: concatenate
        )
        return try? SequenceExtractor.extract(
            request: circular ? Self.circularRequest(request) : request,
            sequenceProvider: { _, start, end in Self.bases(sequence, start, end) },
            chromosomeLength: sequence.count
        ).nucleotideSequence
    }

    private func translate(_ cds: SequenceAnnotation, from sequence: String) -> String? {
        TranslationEngine.translateCDS(
            annotation: cds, sequenceProvider: { start, end in Self.bases(sequence, start, end) }
        )?.protein
    }

    /// Writes a one-feature GenBank record over `circular` or `linear` and returns its file.
    private func writeRecord(
        _ location: String, key: String = "mRNA", qualifiers: [String] = [], circular: Bool
    ) throws -> URL {
        let sequence = circular ? Self.circular : Self.linear
        let name = circular ? "CIRC" : "LIN"
        let topology = circular ? "circular" : "linear  "
        var lines = [
            "LOCUS       \(name)                    \(sequence.count) bp    DNA     \(topology) UNK 01-JAN-2024",
            "DEFINITION  GenBank location model fixture.",
            "ACCESSION   \(name)",
            "VERSION     \(name).1",
            "FEATURES             Location/Qualifiers",
            "     source          1..\(sequence.count)",
            "                     /organism=\"synthetic construct\"",
            "     " + key.padding(toLength: 16, withPad: " ", startingAt: 0) + location,
            "                     /gene=\"part\"",
        ]
        lines += qualifiers.map { "                     " + $0 }
        lines += ["ORIGIN", "        1 \(sequence.lowercased())", "//", ""]
        let url = folder.appendingPathComponent("\(UUID().uuidString).gb")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func readFeature(
        _ location: String, key: String = "mRNA", qualifiers: [String] = [], circular: Bool
    ) throws -> SequenceAnnotation {
        let url = try writeRecord(location, key: key, qualifiers: qualifiers, circular: circular)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        XCTAssertEqual(record.locus.topology, circular ? .circular : .linear)
        return try XCTUnwrap(record.annotations.first { $0.type != .source })
    }

    /// Reads the record as the bundle import does, which leaves out a feature whose location the reader refuses, and
    /// returns the features other than the source with the reader's warnings.
    private func readRecovering(
        _ location: String, key: String, circular: Bool
    ) throws -> (features: [SequenceAnnotation], warnings: [GenBankParseWarning]) {
        let url = try writeRecord(location, key: key, circular: circular)
        let result = try GenBankReader(url: url).readAllRecoveringAnnotationsSync()
        let record = try XCTUnwrap(result.records.first)
        return (record.annotations.filter { $0.type != .source }, result.warnings)
    }

    @MainActor
    private func gff3Rows(_ feature: SequenceAnnotation) async throws -> [(span: String, phase: String)] {
        let url = folder.appendingPathComponent("\(UUID().uuidString).gff3")
        try await GFF3Writer.write([feature], to: url)
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
            .filter { $0.count >= 9 }
            .map { (span: "\($0[3])..\($0[4])", phase: String($0[7])) }
    }

    /// The BED12 row the bundle import writes for the record's one feature (the source feature is skipped).
    @MainActor
    private func bedFields(of genBank: URL) async throws -> [String] {
        let bed = folder.appendingPathComponent("\(UUID().uuidString).bed")
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: genBank, to: bed)
        let rows = try String(contentsOf: bed, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(rows.count, 1)
        let fields = try XCTUnwrap(rows.first).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(fields.count, 14)
        return fields
    }

    /// A database record built from the columns of a BED12 row.
    private func record(from fields: [String]) -> AnnotationDatabaseRecord {
        AnnotationDatabaseRecord(
            name: fields[3], type: fields[12], chromosome: fields[0],
            start: Int(fields[1]) ?? -1, end: Int(fields[2]) ?? -1, strand: fields[5], attributes: fields[13],
            blockCount: Int(fields[9]), blockSizes: fields[10], blockStarts: fields[11]
        )
    }
}
