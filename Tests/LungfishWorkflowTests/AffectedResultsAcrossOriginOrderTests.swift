// AffectedResultsAcrossOriginOrderTests.swift - The affected rows of GFF3 parts stored out of order across a circular origin
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import SQLite3
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF1 item 1 (GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS and GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART).
/// From 01d4cd28b (build 18137) a GFF3 or GTF feature whose end ran past a circular record's length was stored across the
/// origin, and up to Stable 2026.11.27 (18228) its row kept the line's blocks in ascending order with no order text. A
/// transcript kept its intron, and a CDS lost its 5' phase and could read its parts out of order. The fix is cb60b68d1
/// (build 18245). The annotation database does not rebuild on open, so a track an earlier build made keeps the fault.
/// The NCBI GFF3 track of a GenBank download (root `gui-genbank-download`, a step `AnnotationDatabase.createFromGFF3` with
/// its database as output) names a kind of its own, which the tests name by its raw value so the file builds at the base.
final class AffectedResultsAcrossOriginOrderTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let intronRow = "GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS"
    private let cdsRow = "GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART"
    private let stable = "Lungfish 2026.11.27 (18228)"
    private let downloadRoot = "gui-genbank-download"
    private let gff3Step = "AnnotationDatabase.createFromGFF3"
    private let staleCountRowID = "VARIANTS-DELETE-STALE-COUNT"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("across-origin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func downloadKind() throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: "genBankDownloadGFF3Track"), "the kind of the NCBI GFF3 track of a download")
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, "the row of \(id)")
    }

    private func file(_ path: String, _ role: FileRole) -> ProvenanceFileDescriptor {
        ProvenanceFileDescriptor(path: path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: role)
    }

    private func record(_ workflow: String, app: String, inputs: [String] = [], steps: [ProvenanceStep] = []) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.files = inputs.map { file($0, .input) }
        envelope.steps = steps
        return envelope
    }

    /// The record of a GenBank download whose NCBI GFF3 conversion wrote its database, or failed and wrote none.
    private func download(app: String, gff3Built: Bool = true, bedFallback: Bool = false) -> ProvenanceEnvelope {
        var steps = [ProvenanceStep(
            toolName: gff3Step, inputs: [file("/tmp/x/record.gff3", .input)],
            outputs: gff3Built ? [file("/p/NC_001.lungfishref/annotations/ncbi_gff3_annotations.db", .output)] : [],
            exitStatus: gff3Built ? 0 : 1, stderr: gff3Built ? nil : "no usable annotation records"
        )]
        if bedFallback {
            steps.append(ProvenanceStep(
                toolName: "writeGenBankAnnotationsToBED + clipBEDCoordinates + AnnotationDatabase.createFromBED", exitStatus: 0
            ))
        }
        return record(downloadRoot, app: app, steps: steps)
    }

    /// The backlog ids of the rows a record shows, as the Inspector asks for the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testEachRowNamesItsKindsBuildsFixAndWords() throws {
        let download = try downloadKind()
        let whatToDo = "Import the annotation file again with this version and remove the old track, or download the GenBank "
            + "record again."
        let intron = try row(intronRow)
        let cds = try row(cdsRow)
        for row in [intron, cds] {
            XCTAssertEqual(row.kinds, [.annotationTrackImport, download], row.backlogID)
            XCTAssertEqual(row.firstBuild, 18137, "01d4cd28b first stored a GFF3 end past a circular record across the origin")
            XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27 is the newest published build without the fix")
            XCTAssertEqual(row.fixCommit, "cb60b68d1", "the landed GFF3ORIGIN fix")
            XCTAssertEqual(row.whatToDo, whatToDo, row.backlogID)
        }
        XCTAssertEqual(AffectedResults.fixCommitBuilds["cb60b68d1"], 18245, "git rev-list --count cb60b68d1")
        XCTAssertEqual(
            intron.sentence,
            "If this track came from a GFF3 or GTF file, or from NCBI with a GenBank download, on a circular sequence, the "
                + "version that made it kept the intron of a transcript that spans the origin inside that transcript, so that "
                + "transcript is drawn and extracted with its intron."
        )
        // BIO-PROBES item 9: no one measured a phase-0 CDS from a GFF3 track across the origin, so the protein "can" be wrong.
        XCTAssertEqual(
            cds.sentence,
            "If this track came from a GFF3 or GTF file, or from NCBI with a GenBank download, on a circular sequence, the "
                + "version that made it could read a CDS that spans the origin in the wrong frame or with its parts in the wrong "
                + "order, so the protein of that CDS can be wrong."
        )
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(ids.firstIndex(of: cdsRow), ids.firstIndex(of: intronRow).map { $0 + 1 }, "the two rows sit together")
    }

    /// A GFF3 or GTF track of Stable 2026.11.27 or Preview 2026.11.26 shows both rows, one of Preview 2026.11.25 neither.
    func testAGFF3OrGTFTrackShowsBothRowsInTheirBuildsOnly() {
        for app in [stable, "Lungfish 2026.11.26 (18222)"] {
            let gff3 = record(Name.annotationTrackImport, app: app, inputs: ["/data/genes.gff3"])
            XCTAssertEqual(AffectedResults.kind(of: gff3), .annotationTrackImport, app)
            XCTAssertEqual(shown(gff3), [intronRow, cdsRow], app)
            let gtf = record(Name.annotationTrackImport, app: app, inputs: ["/data/genes.gtf.gz"])
            XCTAssertEqual(shown(gtf), [intronRow, cdsRow], "a gzipped GTF track of \(app)")
        }
        let older = record(Name.annotationTrackImport, app: "Lungfish 2026.11.25 (18076)", inputs: ["/data/genes.gff3"])
        XCTAssertFalse(shown(older).contains(intronRow), "18076 cut the end at the last base and stored nothing across the origin")
        XCTAssertFalse(shown(older).contains(cdsRow))
        let fixed = record(Name.annotationTrackImport, app: "Lungfish 2026.11.28 (18245)", inputs: ["/data/genes.gff3"])
        XCTAssertEqual(shown(fixed), [], "the fix build")
    }

    /// A GenBank download whose NCBI GFF3 conversion wrote its database names the download kind and shows both rows. One whose
    /// track came from the GenBank FEATURES through BED names no kind, since that route did not store these rows.
    func testAGenBankDownloadWithItsNCBIGFF3TrackNamesItsKindAndShowsBothRows() throws {
        let kind = try downloadKind()
        let built = download(app: stable)
        XCTAssertEqual(AffectedResults.kind(of: built), kind)
        XCTAssertEqual(shown(built), [intronRow, cdsRow])
        XCTAssertEqual(shown(download(app: "Lungfish 2026.11.26 (18222)")), [intronRow, cdsRow])
        XCTAssertNil(AffectedResults.kind(of: download(app: stable, gff3Built: false, bedFallback: true)),
                     "the GFF3 conversion failed and the BED fallback built the track")
        let bedOnly = record(downloadRoot, app: stable, steps: [ProvenanceStep(
            toolName: "writeGenBankAnnotationsToBED + clipBEDCoordinates + AnnotationDatabase.createFromBED", exitStatus: 0
        )])
        XCTAssertNil(AffectedResults.kind(of: bedOnly), "no NCBI GFF3 track")
        XCTAssertNil(AffectedResults.kind(of: record("lungfish fetch genbank", app: stable, steps: built.steps)),
                     "another root with the same step is not a download")
    }

    /// A reference bundle with one variant track whose manifest says `stored` over a database of `rows` variants, as
    /// `AffectedResultsAFF5Tests.variantBundle(_:stored:rows:)` builds it.
    private func variantBundle(_ name: String, stored: Int?, rows: Int) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("variants", isDirectory: true), withIntermediateDirectories: true
        )
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(bundle.appendingPathComponent("variants/calls.db").path, &db), SQLITE_OK)
        let inserts = (0..<rows).map { "INSERT INTO variants (chromosome, position) VALUES ('chr1', \($0 * 10 + 1));" }
        let sql = "CREATE TABLE variants (id INTEGER PRIMARY KEY, chromosome TEXT, position INTEGER);" + inserts.joined()
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let track = VariantTrackInfo(
            id: "calls", name: "calls", path: "variants/calls.vcf.gz", indexPath: "variants/calls.vcf.gz.tbi",
            databasePath: "variants/calls.db", variantCount: stored
        )
        try BundleManifest(
            name: name, identifier: "org.lungfish.test.\(name)",
            source: SourceInfo(organism: "Test organism", assembly: "Test assembly"), variants: [track], recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    /// AFF1 review blocker 1. The Inspector reads the download kind of a reference bundle at once, as it does the four kinds
    /// beside it, so the kind belongs in `referenceBundleKinds`, which lets `rows(for:kind:recordFolder:)` add the rows a
    /// bundle holds by its files. A download bundle whose variant count a `variants delete` left stale shows that row.
    func testAGenBankDownloadBundleKeepsTheNarrowerRowsOfItsFiles() throws {
        let kind = try downloadKind()
        XCTAssertTrue(AffectedResults.referenceBundleKinds.contains(kind), "the Inspector names it at once, as it does the four kinds beside it")
        let nine = try variantBundle("nine", stored: 9, rows: 8)
        let older = download(app: "Lungfish 2026.11.23 (15288)")
        XCTAssertEqual(AffectedResults.rows(for: older, kind: kind, recordFolder: nine).map(\.backlogID), [staleCountRowID])
        let eight = try variantBundle("eight", stored: 8, rows: 8)
        XCTAssertEqual(AffectedResults.rows(for: older, kind: kind, recordFolder: eight).map(\.backlogID), [], "the counts agree")
    }

    /// No other kind shows either row.
    func testNoOtherKindShowsEitherRow() throws {
        let kinds = try row(intronRow).kinds
        for kind in AffectedResultKind.allCases where !kinds.contains(kind) {
            let ids = AffectedResults.rows(forAppVersion: stable, kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(intronRow), "\(kind)")
            XCTAssertFalse(ids.contains(cdsRow), "\(kind)")
        }
    }

    /// The rows hold 18137 to 18228, and a candidate packaged before the fix, but not the fix.
    func testTheRowsHoldTheirBuildsAndACandidateBeforeTheFix() throws {
        for id in [intronRow, cdsRow] {
            let row = try row(id)
            XCTAssertTrue(row.holds(build: 18137), id)
            XCTAssertTrue(row.holds(build: 18228), id)
            XCTAssertFalse(row.holds(build: 18136), id)
            XCTAssertTrue(row.mayHold(build: 18244), "a candidate packaged before cb60b68d1")
            XCTAssertFalse(row.mayHold(build: 18245), "cb60b68d1 is build 18245")
        }
    }
}
