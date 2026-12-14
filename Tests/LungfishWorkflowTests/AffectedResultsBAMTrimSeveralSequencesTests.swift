// AffectedResultsBAMTrimSeveralSequencesTests.swift - The affected row of a BAM primer trim over several sequences
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// F12 (KNOWN-ISSUES-BIO-2 items 1 and 4, REV-F10 B2). iVar matches primers to reads by position and ignores sequence
/// names, so every BAM primer trim from the first one, 4bdbda699 (1539), up to Preview 2026.12.1 (18407) whose primer scheme
/// or BAM covered more than one sequence clipped reads with the primers of another sequence. A trimmed BAM whose record
/// names such a scheme, or whose index lists more than one sequence, shows the row, and a variant track called from it
/// carries the row as it carries the other trim rows.
///
/// The row is read by its backlog id and the kinds by what ``AffectedResults/kind(of:)`` returns, so the tests build
/// where the row does not exist yet.
final class AffectedResultsBAMTrimSeveralSequencesTests: XCTestCase {
    private let rowID = "BAM-PRIMER-TRIM-SEVERAL-SEQUENCES"
    private let strandlessRowID = "PRIMER-BED-NO-STRAND-WRONG-TRIM"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("f12-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private static let oneSequence = "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\t1\t-\n"
    private static let twoSequences = "segA\t30\t54\tflu_1_LEFT\t1\t+\nsegA\t385\t410\tflu_1_RIGHT\t1\t-\n"
        + "segB\t30\t54\tflu_2_LEFT\t1\t+\nsegB\t385\t410\tflu_2_RIGHT\t1\t-\n"
    private static let twoSequencesNoStrand = "segA\t30\t54\tflu_1_LEFT\tflu_1\nsegA\t385\t410\tflu_1_RIGHT\tflu_1\n"
        + "segB\t30\t54\tflu_2_LEFT\tflu_2\nsegB\t385\t410\tflu_2_RIGHT\tflu_2\n"

    /// An imported primer scheme bundle whose `primers.bed` is `bed`, with no reference, as v2026.11.27 imported one.
    private func scheme(_ bed: String) throws -> URL {
        let bundle = root.appendingPathComponent("scheme-\(UUID().uuidString).lungfishprimers", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = """
            {"schema_version": 1, "name": "scheme", "display_name": "scheme",
             "reference_accessions": [{"accession": "MN908947.3", "canonical": true}],
             "primer_count": 4, "amplicon_count": 2, "source": "imported", "created": "2026-11-20T00:00:00Z"}
            """
        try Data(manifest.utf8).write(to: bundle.appendingPathComponent("manifest.json"))
        try Data(bed.utf8).write(to: bundle.appendingPathComponent("primers.bed"))
        try Data("# scheme\n".utf8).write(to: bundle.appendingPathComponent("PROVENANCE.md"))
        return bundle
    }

    /// A stand-in BAM file and a real BAI index of `count` references that hold no reads, which is what `samtools index`
    /// writes for a header of `count` @SQ lines and no reads: the magic, the reference count, and for each reference no bin
    /// and no linear offset.
    private func bam(_ name: String, sequences count: Int) throws -> URL {
        let bam = root.appendingPathComponent("\(name).bam")
        try Data("bam".utf8).write(to: bam)
        var index = Data("BAI\u{1}".utf8)
        let words = [Int32(count)] + Array(repeating: Int32(0), count: count * 2)
        for word in words { withUnsafeBytes(of: word.littleEndian) { index.append(contentsOf: $0) } }
        try index.write(to: URL(fileURLWithPath: bam.path + ".bai"))
        return bam
    }

    /// The record of a BAM primer trim of `source` into `trimmed` with the scheme at `bundle`, made by `app`, as
    /// `BAMPrimerTrimPipeline.swift` writes it beside the trimmed BAM and as the Inspector's lookup reads it.
    private func trimRecord(
        scheme bundle: URL, source: URL, trimmed: URL, app: String = "Lungfish 2026.12.1 (18407)"
    ) throws -> ProvenanceEnvelope {
        let provenance = trimProvenance(scheme: bundle, source: source, trimmed: trimmed, app: app)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let sidecar = PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: trimmed)
        return try PrimitiveProvenanceEnvelopeAdapter.decode(try encoder.encode(provenance), sourceURL: sidecar).envelope
    }

    private func trimProvenance(scheme bundle: URL, source: URL, trimmed: URL, app: String) -> BAMPrimerTrimProvenance {
        BAMPrimerTrimProvenance(
            operation: "primer-trim",
            primerScheme: .init(bundleName: "scheme", bundleSource: "imported", bundleVersion: nil, canonicalAccession: "MN908947.3"),
            sourceBAMRelativePath: source.lastPathComponent, ivarVersion: "1.4.4",
            ivarTrimArgs: ["trim", "-b", bundle.path + "/primers.bed", "-i", source.path],
            timestamp: Date(timeIntervalSince1970: 1_797_000_000),
            workflowVersion: app,
            resolvedOptions: [
                "primer_scheme": bundle.path, "target_reference": "MN908947.3",
                "source_bam": source.path, "output_bam": trimmed.path,
            ],
            inputFiles: [
                ProvenanceRecorder.fileRecord(url: source, format: .bam, role: .input),
                ProvenanceRecorder.fileRecord(url: URL(fileURLWithPath: source.path + ".bai"), role: .index),
                ProvenanceRecorder.fileRecord(url: bundle.appendingPathComponent("primers.bed"), format: .bed, role: .reference),
            ],
            outputFiles: [
                ProvenanceRecorder.fileRecord(url: trimmed, format: .bam, role: .output),
                ProvenanceRecorder.fileRecord(url: URL(fileURLWithPath: trimmed.path + ".bai"), role: .index),
            ]
        )
    }

    /// The rows a trimmed BAM shows, whose Inspector kind is the one its record names (`ProvenanceInspectorViewModel+Affected.swift:61`).
    private func shownOnTrim(_ envelope: ProvenanceEnvelope) -> [String] {
        AffectedResults.kind(of: envelope).map { AffectedResults.rows(for: envelope, kind: $0).map(\.backlogID) } ?? []
    }

    // MARK: - The trimmed BAM

    /// Red at the base, which has no row for the fault. BIO's measured case: a one-sequence scheme on a BAM of several.
    func testATrimOfABAMOfTwoSequencesWithAOneSequenceSchemeShowsTheRow() throws {
        let source = try bam("source", sequences: 2)
        let trimmed = try bam("trimmed", sequences: 2)
        for app in ["Lungfish 2026.12.1 (18407)", "Lungfish 2026.11.28 (18372)", "Lungfish 2026.11.27 (18228)",
                    "Lungfish 2026.11.23 (15288)", "Lungfish 2026.9.50 (5439)"] {
            let record = try trimRecord(scheme: try scheme(Self.oneSequence), source: source, trimmed: trimmed, app: app)
            XCTAssertEqual(shownOnTrim(record), [rowID], app)
        }
    }

    /// Red at the base. A scheme imported with primers of two sequences, which v2026.11.27 trimmed with no words.
    func testATrimWithASchemeOfTwoSequencesShowsTheRow() throws {
        let record = try trimRecord(
            scheme: try scheme(Self.twoSequences), source: try bam("source", sequences: 1), trimmed: try bam("trimmed", sequences: 1)
        )
        XCTAssertEqual(shownOnTrim(record), [rowID])
    }

    /// A trimmed BAM whose source index is gone still shows the row from its own index, since iVar copies the header.
    func testTheTrimmedBAMsOwnIndexIsEnough() throws {
        let source = root.appendingPathComponent("gone.bam")
        let record = try trimRecord(scheme: try scheme(Self.oneSequence), source: source, trimmed: try bam("trimmed", sequences: 3))
        XCTAssertEqual(shownOnTrim(record), [rowID])
    }

    /// The green pins. One sequence on both sides shows no row, nor does a record that names no build.
    func testATrimOfOneSequenceShowsNoRow() throws {
        let source = try bam("source", sequences: 1)
        let trimmed = try bam("trimmed", sequences: 1)
        XCTAssertEqual(shownOnTrim(try trimRecord(scheme: try scheme(Self.oneSequence), source: source, trimmed: trimmed)), [])
        let twoDev = try trimRecord(
            scheme: try scheme(Self.twoSequences), source: try bam("source2", sequences: 2), trimmed: try bam("trimmed2", sequences: 2),
            app: "Lungfish dev"
        )
        XCTAssertEqual(shownOnTrim(twoDev), [], "no build number")
    }

    /// Red at the base. A strandless scheme of two sequences shows its own row and this one, in table order.
    func testAStrandlessTrimOfTwoSequencesShowsBothRows() throws {
        let record = try trimRecord(
            scheme: try scheme(Self.twoSequencesNoStrand), source: try bam("source", sequences: 2),
            trimmed: try bam("trimmed", sequences: 2), app: "Lungfish 2026.11.23 (15288)"
        )
        XCTAssertEqual(shownOnTrim(record), [strandlessRowID, rowID])
    }

    // MARK: - The row and its builds

    func testTheRowNamesItsBuildsAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.firstBuild, 1539, "4bdbda699, the first BAM primer trim")
        XCTAssertEqual(row.lastBuild, 18407, "Preview 2026.12.1, the newest published build, trims a BAM of several sequences")
        XCTAssertEqual(
            row.sentence,
            "If the primer scheme or the BAM covered more than one sequence, the trim of this alignment, or of the one these variants were called from, clipped reads with the primers of another sequence."
        )
        XCTAssertEqual(row.whatToDo, "Redo the trim one sequence at a time, then call the variants again from the new alignments.")
        XCTAssertNotNil(AffectedResults.fixCommitBuilds[row.fixCommit], "the fix commit names its build")
    }

    /// Red at the base, whose table ended at Stable 2026.11.27, so a record of either later Preview named no build.
    func testTheTwoPreviewsAfterStable20261127ArePublished() {
        XCTAssertTrue(AffectedResults.publishedReleases.contains(.init("2026.11.28", 18372)), "git rev-list --count v2026.11.28")
        XCTAssertTrue(AffectedResults.publishedReleases.contains(.init("2026.12.1", 18407)), "git rev-list --count v2026.12.1")
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.28"), 18229...18372)
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.12.1"), 18373...18407)
    }

    // MARK: - A variant track called from the trimmed BAM

    /// Red at the base. A `lungfish variants call` record that read the trimmed BAM carries the trim's row, held against
    /// the builds of the trim's record (``AffectedResults/rowsOfTheTrimBehind(_:bundle:)``).
    func testAVariantCallFromSuchATrimCarriesTheRow() throws {
        let trimmed = try bam("trimmed", sequences: 2)
        let provenance = trimProvenance(
            scheme: try scheme(Self.oneSequence), source: try bam("source", sequences: 2), trimmed: trimmed,
            app: "Lungfish 2026.12.1 (18407)"
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(provenance).write(to: PrimerTrimProvenanceLoader.sidecarURL(forBAMAt: trimmed))
        var call = ProvenanceEnvelope.fixture()
        call.workflowName = "lungfish variants call"
        call.files = [ProvenanceFileDescriptor(
            path: trimmed.path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 3, format: .bam, role: .input
        )]
        XCTAssertEqual(AffectedResults.rowsOfTheTrimBehind(call).map(\.backlogID), [rowID])
    }
}
