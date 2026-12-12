// AffectedResultsVariantAliasExtractionTests.swift - The affected row of an extraction that left out calls the viewer shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// EXTRACT-VARIANT-ZERO-CALL-ALIAS (BIO S1, ruling BIO-UNDER-RATED item 5, `docs/contracts/SCOPE-AND-DELIVERY.md`, Affected
/// results). Up to 18228 Extract Sequence placed a VCF chromosome named otherwise than the reference by name, then by its
/// furthest call within 20% of the length, while the viewer placed it by its `##contig` length within 10 bp. A track whose
/// calls lay in the first part of the sequence, such as MN908947.3 on an NC_045512.2 bundle, copied none, and the bundle
/// dropped it with no word. The fix does not repair a bundle on open, since its calls were never copied. A record shows the
/// row when a variant track of its source bundle holds calls in the recorded region on the chromosome the viewer shows there,
/// and the old rule did not read that chromosome.
///
/// The smallest input, counted by hand: the 60 bases below as NC_045512.2, four calls on MN908947.3 (`##contig` length 60)
/// at 1-based 5, 12, 20 and 27. The recorded region 9-24 (0-based, half open) holds the calls at 12 and 20. The old rule
/// compared the furthest call, 27, with 60, a gap of 33 against a tolerance of 12, so it read only NC_045512.2.
///
/// The new kind is read through the rows of `.sequenceExtractionBundle`, so these tests build where it does not exist yet.
final class AffectedResultsVariantAliasExtractionTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let rowID = "EXTRACT-VARIANT-ZERO-CALL-ALIAS"
    /// The landed fix (build 18257). Its review fix 1ef337911 (18260) changes only which left-out track is named.
    private let fixCommit = "7bf49e7fa"
    private static let sequence = "ATGCTAGCATGCGATCGATCGTAGCTAGCTAGGATCCATGCAAGCTTGCATGCCTGCAGG"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("varaliasaff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A source bundle of the 60 bases as NC_045512.2 with one variant track of `calls` (1-based position and ALT, four by
    /// default) on `contig`, `##contig` length 60. The REF of each call is the base of the sequence at its position.
    private func makeSource(
        contig: String, name: String = "Source", calls positions: [(Int, String)] = [(5, "A"), (12, "T"), (20, "G"), (27, "C")]
    ) throws -> URL {
        XCTAssertEqual(Self.sequence.count, 60)
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        let variants = bundle.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
        let bases = Array(Self.sequence)
        let calls = positions.map { position, alt in
            "\(contig)\t\(position)\t.\t\(bases[position - 1])\t\(alt)\t50\tPASS\t.\tGT\t0/1"
        }
        let vcf = root.appendingPathComponent("\(name).vcf")
        try (["##fileformat=VCFv4.2", "##contig=<ID=\(contig),length=60>",
              "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">",
              "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1"] + calls)
            .joined(separator: "\n").appending("\n").write(to: vcf, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcf, outputURL: variants.appendingPathComponent("calls.db"))
        try BundleManifest(
            formatVersion: "1.0", name: name, identifier: "org.lungfish.tests.\(name)",
            source: SourceInfo(organism: "Severe acute respiratory syndrome coronavirus 2", assembly: "NC_045512.2"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 60,
                chromosomes: [ChromosomeInfo(name: "NC_045512.2", length: 60, offset: 13, lineBases: 60, lineWidth: 61)]
            ),
            variants: [VariantTrackInfo(
                id: "calls", name: "calls", path: "variants/calls.db", indexPath: "variants/calls.db",
                databasePath: "variants/calls.db", variantType: .snp, variantCount: 4
            )]
        ).save(to: bundle)
        return bundle
    }

    /// The record of `lungfish extract sequence --bundle` from `source` for the 0-based, half-open `start` to `end` of
    /// NC_045512.2, with the build `app`, as `SequenceExtractionPipeline.extractionResolvedOptions` names the region.
    private func record(
        source: URL, start: Int = 9, end: Int = 24, joined: Bool = false, app: String = "Lungfish 2026.11.27 (18228)"
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = Name.extractSequence
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(
            explicit: ["source_bundle": .file(source), "concatenate_exons": .boolean(joined)],
            resolvedDefaults: [
                "source_bundle": .file(source), "chromosome": .string("NC_045512.2"), "start": .integer(start),
                "end": .integer(end), "coordinate_system": .string("0-based half-open"),
                "concatenate_exons": .boolean(joined),
            ]
        )
        envelope.argv = ["lungfish-cli", "extract", "sequence", source.path, "NC_045512.2:\(start + 1)-\(end)", "--bundle",
                         "-o", root.appendingPathComponent("Out.lungfishref").path]
            + (joined ? ["--concatenate-exons"] : [])
        return envelope
    }

    /// The ids of the rows the record shows under the kind it names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testAnOldExtractionThatLeftOutCallsTheViewerShowsShowsTheRow() throws {
        let source = try makeSource(contig: "MN908947.3")
        XCTAssertTrue(shown(record(source: source)).contains(rowID), "\(shown(record(source: source)))")
        var window = record(source: source)
        window.workflowName = Name.guiSequenceExtraction
        window.argv = ["lungfish-cli", "sequence", "extract-bundle", "--source-bundle", source.path,
                       "--chromosome", "NC_045512.2", "--start", "9", "--end", "24"]
        XCTAssertTrue(shown(window).contains(rowID), "the window's own route records the same region: \(shown(window))")
    }

    func testAnExtractionTheOldRuleReadRightShowsNoRow() throws {
        let exact = try makeSource(contig: "NC_045512.2", name: "Exact")
        XCTAssertFalse(shown(record(source: exact)).contains(rowID), "a VCF that names the chromosome as the bundle does")
        let source = try makeSource(contig: "MN908947.3")
        XCTAssertFalse(
            shown(record(source: source, start: 30, end: 60)).contains(rowID), "a region that holds no call kept none either")
        XCTAssertFalse(shown(record(source: source, joined: true)).contains(rowID), "joined exons copy no variant track")
        // The old rule's fallback placed MN908947.3 by its furthest call: 58 against 60 is a gap of 2, within the tolerance
        // of 12 (20% of 60), so it copied the calls at 12 and 20. The base at 58 is A.
        let reach = try makeSource(contig: "MN908947.3", name: "Reach", calls: [(12, "T"), (20, "G"), (58, "G")])
        XCTAssertFalse(shown(record(source: reach)).contains(rowID), "calls up to the last fifth, which the old rule placed")
        let gone = root.appendingPathComponent("Gone.lungfishref", isDirectory: true)
        XCTAssertFalse(shown(record(source: gone)).contains(rowID), "a source that cannot be read shows no row")
    }

    func testAnExtractionMadeAfterTheFixShowsNoRow() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertNil(row.firstBuild, "every older build placed a renamed chromosome by its furthest call")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27 is the last published build without the fix")
        XCTAssertEqual(row.fixCommit, fixCommit)
        let fixBuild = try XCTUnwrap(AffectedResults.fixCommitBuilds[fixCommit], "the build of the fix commit")
        XCTAssertGreaterThan(fixBuild, 18228)
        XCTAssertTrue(row.holds(build: 18228))
        XCTAssertFalse(row.holds(build: 18229))
        XCTAssertFalse(row.mayHold(build: fixBuild), "the build of the fix commit holds it")
        let source = try makeSource(contig: "MN908947.3")
        XCTAssertFalse(shown(record(source: source, app: "Lungfish 2026.12.1 (99999)")).contains(rowID), "a later build")
        XCTAssertTrue(
            shown(record(source: source, app: "Lungfish 2026.11.16 (14223)")).contains(rowID), "an older build shows it too")
    }

    func testTheRowNamesItsWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.sentence, "A variant track of the source reference names this chromosome by another name, such as "
            + "MN908947.3 for NC_045512.2, and the version that made this bundle left out that track's calls in the region "
            + "with no warning, though the viewer shows them.")
        // Not "every call the viewer shows": a call that straddles an end of the region is left out on purpose
        // (`VariantDatabase+RegionExtraction.swift`, review EXTRACTVAR section 4).
        XCTAssertEqual(
            row.whatToDo, "Extract the region again with this version, which copies the calls of that variant track inside the region.")
    }
}
