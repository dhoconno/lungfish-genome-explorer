// ProvenanceInspectorBEDLineEndAffectedTests.swift - The Inspector names a bundle whose BED track kept a line end
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF5, ANNOTATION-BED-CRLF-ONE-LINE. A reference bundle whose record names none of the three reference-bundle kinds
// (an attach of a BED file at its root, a download, a FASTA import) names the kind of a BED track an older build stored as
// one line when such a track is in its manifest (ruling PA2 item 4). The lookup reads the bundle off the main actor and
// asks for its rows with the bundle as the record's folder (`ProvenanceInspectorViewModel.swift:567-581`).

import XCTest
import SQLite3
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorBEDLineEndAffectedTests: XCTestCase {
    private let rowID = "ANNOTATION-BED-CRLF-ONE-LINE"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff5-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A reference bundle with one track attached from `source`, its first row's strand set to `strand` when given, as a
    /// build up to 15288 stored it.
    private func bundle(_ name: String, source: String, strand: String?) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("annotations", isDirectory: true), withIntermediateDirectories: true
        )
        let bed = root.appendingPathComponent("\(name)-lf.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\nchr1\t200\t260\tgeneB\t0\t-\n".utf8).write(to: bed)
        let path = "annotations/track.db"
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: bundle.appendingPathComponent(path))
        if let strand {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_open_v2(bundle.appendingPathComponent(path).path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            let sql = "UPDATE annotations SET strand = '\(strand)' WHERE rowid = (SELECT min(rowid) FROM annotations)"
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        let track = AnnotationTrackInfo(
            id: "track", name: "track", description: "Imported from \(URL(fileURLWithPath: source).lastPathComponent)",
            path: path, databasePath: path, annotationType: .custom, featureCount: 1, source: source
        )
        try BundleManifest(
            name: name, identifier: "org.lungfish.test.\(name)",
            source: SourceInfo(organism: "Test organism", assembly: "Test assembly"), annotations: [track], recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    private func record(_ workflow: String, app: String = "Lungfish 2026.11.23 (15288)", input: String) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.files = [ProvenanceFileDescriptor(
            path: input, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
        )]
        return envelope
    }

    private func bedAttach(app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        record(AffectedResults.RecordName.annotationTrackImport, app: app, input: "/data/sites.bed")
    }

    private func kind(_ type: SidebarItemType?, _ bundle: URL, _ envelope: ProvenanceEnvelope?) -> AffectedResultKind? {
        let item = ProvenanceInspectableItem(url: bundle, sidebarType: type, contentMode: .genomics, displayName: "result")
        return ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)
    }

    /// The rows the lookup gives a reference bundle, read with the bundle as the folder of its record.
    private func shown(_ bundle: URL, _ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = kind(.referenceBundle, bundle, envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind, recordFolder: bundle).map(\.backlogID)
    }

    func testABundleThatAttachedABEDFileWithCRLFOrCRLineEndsShowsTheRow() throws {
        let crlf = try bundle("crlf", source: "/data/sites.bed", strand: "+' || char(13) || char(10) || 'chr1")
        XCTAssertEqual(kind(.referenceBundle, crlf, bedAttach())?.rawValue, "annotationBEDTrackOneLine")
        XCTAssertEqual(shown(crlf, bedAttach()), [rowID])
        XCTAssertEqual(shown(crlf, bedAttach(app: "Lungfish 2026.11.21 (15190)")), [rowID], "Stable 2026.11.21")
        let download = record("lungfish fetch genbank", app: "Lungfish 2026.11.14 (13927)", input: "/data/record.gb")
        XCTAssertEqual(shown(crlf, download), [rowID], "a record of any other root that names no kind")
        let cr = try bundle("cr", source: "/data/sites.bed", strand: "+' || char(13) || 'chr1")
        XCTAssertEqual(shown(cr, bedAttach()), [rowID], "lone CR line ends")
    }

    func testACleanBundleALaterBuildOrAnotherSidebarTypeShowsNoRow() throws {
        let lf = try bundle("lf", source: "/data/sites.bed", strand: nil)
        XCTAssertNil(kind(.referenceBundle, lf, bedAttach()), "an LF BED file")
        let gff3 = try bundle("gff3", source: "/data/genes.gff3", strand: "+' || char(13) || char(10) || 'chr1")
        XCTAssertNil(kind(.referenceBundle, gff3, bedAttach()), "a GFF3 track")
        let crlf = try bundle("crlf", source: "/data/sites.bed", strand: "+' || char(13) || char(10) || 'chr1")
        XCTAssertNil(kind(.referenceBundle, crlf, nil), "no record")
        XCTAssertEqual(shown(crlf, bedAttach(app: "Lungfish 2026.11.24 (17200)")), [], "a build with the fix")
        XCTAssertEqual(shown(crlf, bedAttach(app: "Lungfish 2026.11.23 (dev)")), [], "a build with no number")
        for type: SidebarItemType? in [.genotypeResultBundle, .fastqBundle, .folder, nil, .sequence, .registeredBundle] {
            XCTAssertNotEqual(kind(type, crlf, bedAttach())?.rawValue, "annotationBEDTrackOneLine", "\(String(describing: type))")
        }
    }

    // MARK: - VARIANT-METADATA-IMPORT-COMMIT-IGNORED (ruling SV3 Q5)

    private let metadataRowID = "VARIANT-METADATA-IMPORT-COMMIT-IGNORED"

    /// The app's sample metadata import step (`VariantSampleMetadataImportService.swift:184-191`), or the command line's,
    /// with the build of the run that joined it to a standing record (`SampleMetadataImportRecordJoin.swift:68`).
    private func metadataImport(app: String?, cli: Bool = false) -> ProvenanceStep {
        let argv = cli
            ? ["lungfish-cli", "variants", "import-sample-metadata", "/p/B.lungfishref", "/data/samples.tsv", "--metadata-format", "tsv"]
            : [LungfishAppIdentity.recordedToolName, "variant-sample-metadata", "import", "--metadata", "/data/samples.tsv",
               "--bundle", "/p/B.lungfishref", "--format", "tsv"]
        var step = ProvenanceStep(
            toolName: argv[0], toolVersion: "2026.11.23", argv: argv, inputs: [], outputs: [], exitStatus: 0,
            wallTimeSeconds: 1, stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )
        step.runtimeIdentity = app.map { ProvenanceRuntimeIdentity(appVersion: $0) }
        return step
    }

    func testABundleWhoseRecordHoldsTheAppsSampleMetadataImportShowsTheMetadataRow() throws {
        let plain = root.appendingPathComponent("plain.lungfishref", isDirectory: true)
        var own = record("Variant sample metadata import", app: "Lungfish 2026.11.21 (15190)", input: "/data/samples.tsv")
        own.steps = [metadataImport(app: nil)]
        XCTAssertEqual(kind(.referenceBundle, plain, own)?.rawValue, "variantSampleMetadataImport", "the import's own record")
        XCTAssertEqual(shown(plain, own), [metadataRowID])
        var joined = record("lungfish fetch genbank", app: "Lungfish 2026.11.14 (13927)", input: "/data/record.gb")
        joined.steps = [metadataImport(app: "Lungfish 2026.11.23 (15288)")]
        XCTAssertEqual(shown(plain, joined), [metadataRowID], "a step joined to a download's record")
        let crlf = try bundle("crlf", source: "/data/sites.bed", strand: "+' || char(13) || char(10) || 'chr1")
        XCTAssertEqual(shown(crlf, joined), [rowID, metadataRowID], "both rows, in table order")
    }

    func testAFixedBuildOrTheCommandLinesImportShowsNoMetadataRow() {
        let plain = root.appendingPathComponent("plain.lungfishref", isDirectory: true)
        var joined = record("lungfish fetch genbank", app: "Lungfish 2026.11.14 (13927)", input: "/data/record.gb")
        joined.steps = [metadataImport(app: "Lungfish 2026.11.24 (17200)")]
        XCTAssertNil(kind(.referenceBundle, plain, joined), "a step joined by a build with the fix")
        joined.steps = [metadataImport(app: "Lungfish 2026.11.23 (15288)", cli: true)]
        XCTAssertNil(kind(.referenceBundle, plain, joined), "the command line's import")
        joined.steps = [metadataImport(app: "Lungfish 2026.11.23 (15288)")]
        XCTAssertNil(kind(.fastqBundle, plain, joined), "not a reference bundle")
    }

    // MARK: - VARIANTS-DELETE-STALE-COUNT (ruling AFF9)

    private let staleCountRowID = "VARIANTS-DELETE-STALE-COUNT"

    /// A reference bundle with one variant track whose manifest says `stored` over a database of `rows` variants, the bundle
    /// a 2026.11.23 `lungfish-cli variants delete` left (review VDCNT, "1 track (9 variants)" over 8).
    private func variantBundle(_ name: String, stored: Int, rows: Int) throws -> URL {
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

    /// The record the 2026.11.23 delete wrote at the bundle's root, with one step of the command line.
    private func cliDelete(app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        var envelope = record("Variant deletion", app: app, input: "/p/B.lungfishref/manifest.json")
        envelope.argv = ["lungfish-cli", "variants", "delete", "/p/B.lungfishref", "--variant-ids", "calls:9"]
        envelope.steps = [ProvenanceStep(
            toolName: "lungfish-cli", toolVersion: "2026.11.23", argv: envelope.argv, inputs: [], outputs: [], exitStatus: 0,
            wallTimeSeconds: 1, stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )]
        return envelope
    }

    func testABundleWhoseCLIDeleteLeftItsCountShowsTheStaleCountRow() throws {
        let nine = try variantBundle("nine", stored: 9, rows: 8)
        XCTAssertEqual(kind(.referenceBundle, nine, cliDelete())?.rawValue, "variantDeletionStaleCount")
        XCTAssertEqual(shown(nine, cliDelete()), [staleCountRowID])
        XCTAssertEqual(shown(nine, cliDelete(app: "Lungfish 2026.11.21 (15190)")), [staleCountRowID], "Stable 2026.11.21")
        let crlf = try bundle("crlf", source: "/data/sites.bed", strand: "+' || char(13) || char(10) || 'chr1")
        let both = try variantBundle("both", stored: 9, rows: 8)
        try FileManager.default.copyItem(at: crlf.appendingPathComponent("annotations"), to: both.appendingPathComponent("annotations"))
        var manifest = try BundleManifest.load(from: both)
        manifest = BundleManifest(
            name: manifest.name, identifier: manifest.identifier, source: manifest.source,
            annotations: try BundleManifest.load(from: crlf).annotations, variants: manifest.variants, recordStore: nil
        )
        try manifest.save(to: both)
        XCTAssertEqual(shown(both, cliDelete()), [rowID, staleCountRowID], "both rows, in table order")
    }

    func testABundleWhoseCountAgreesOrAFixedBuildShowsNoStaleCountRow() throws {
        let eight = try variantBundle("eight", stored: 8, rows: 8)
        XCTAssertNil(kind(.referenceBundle, eight, cliDelete()), "counts agree")
        let nine = try variantBundle("nine", stored: 9, rows: 8)
        XCTAssertEqual(shown(nine, cliDelete(app: "Lungfish 2026.11.24 (17200)")), [], "a build with the fix")
        XCTAssertNil(kind(.referenceBundle, nine, nil), "no record")
        XCTAssertNotEqual(kind(.fastqBundle, nine, cliDelete())?.rawValue, "variantDeletionStaleCount", "not a reference bundle")
    }

    // MARK: - VCF-GZ-BUNDLE-CREATE-ZERO-COUNT (ruling VCFGZ Q5)

    func testABundleCreateOfAGzippedVCFThatStoredZeroShowsTheGzipRow() throws {
        let gz = try variantBundle("gz", stored: 0, rows: 9)
        var create = record("lungfish bundle create", input: "/data/x.vcf.gz")
        create.argv = ["lungfish-cli", "bundle", "create", "--fasta", "/data/genome.fasta", "--variant", "/data/x.vcf.gz"]
        XCTAssertEqual(kind(.referenceBundle, gz, create)?.rawValue, "bundleCreateGzipVariantZeroCount")
        XCTAssertEqual(shown(gz, create), ["VCF-GZ-BUNDLE-CREATE-ZERO-COUNT"])
        XCTAssertNil(kind(.referenceBundle, try variantBundle("gz-nine", stored: 9, rows: 9), create), "9 over 9")
    }
}
