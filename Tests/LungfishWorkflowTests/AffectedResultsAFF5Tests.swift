// AffectedResultsAFF5Tests.swift - The affected row of a BED track that an older build stored as one line
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import SQLite3
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF5 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), ANNOTATION-BED-CRLF-ONE-LINE. Builds from 4b37d5d59
/// (54) to 15288 split an attached BED file only at "\n", so a file with CRLF or lone CR line ends was one line, and its one
/// stored row keeps the carriage return in a text column (ruling PA2 item 4). The row shows on a reference bundle whose
/// track attached from a BED file holds such a row. The Inspector names the kind on a bundle whose record names no other
/// kind (`ProvenanceInspectorBEDLineEndAffectedTests`). Here a bundle whose record names one of the three reference-bundle
/// kinds shows the row beside that kind's rows.
///
/// The new kind is read by raw value, so the tests build where it does not exist yet. A fixed builder no longer stores the
/// old row, so the builder makes the database from an LF file and the old build's text is written into its first row.
final class AffectedResultsAFF5Tests: XCTestCase {
    private let rowID = "ANNOTATION-BED-CRLF-ONE-LINE"
    private let twoLines = "chr1\t10\t60\tgeneA\t0\t+\nchr1\t200\t260\tgeneB\t0\t-\n"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    /// A reference bundle with one track per entry of `tracks`: the attached file's path, and the column and text a build up
    /// to 15288 left in the first row, or nil for a row an LF file gave.
    private func bundle(_ name: String, tracks: [(source: String, stored: (column: String, text: String)?)]) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("annotations", isDirectory: true), withIntermediateDirectories: true
        )
        let bed = root.appendingPathComponent("\(name)-lf.bed")
        try Data(twoLines.utf8).write(to: bed)
        var infos: [AnnotationTrackInfo] = []
        for (index, track) in tracks.enumerated() {
            let path = "annotations/track\(index).db"
            let database = bundle.appendingPathComponent(path)
            _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
            if let stored = track.stored { try write(stored.text, into: stored.column, of: database) }
            infos.append(AnnotationTrackInfo(
                id: "track\(index)", name: "track\(index)",
                description: "Imported from \(URL(fileURLWithPath: track.source).lastPathComponent)", path: path,
                databasePath: path, annotationType: .custom, featureCount: track.stored == nil ? 2 : 1, source: track.source
            ))
        }
        try BundleManifest(
            name: name, identifier: "org.lungfish.test.\(name)",
            source: SourceInfo(organism: "Test organism", assembly: "Test assembly"), annotations: infos, recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    /// Sets `column` of the database's first row to `text`, as the old builder stored it.
    private func write(_ text: String, into column: String, of database: URL) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        var statement: OpaquePointer?
        let sql = "UPDATE annotations SET \(column) = ? WHERE rowid = (SELECT min(rowid) FROM annotations)"
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    /// The strand a two-line BED6 file with CRLF line ends left (PA2 red, `"+\r\nchr1"`), and with lone CR line ends.
    private let crlfStrand = (column: "strand", text: "+\r\nchr1\t200\t260\tgeneB\t0\t-\r\n")
    private let crStrand = (column: "strand", text: "+\rchr1\t200\t260\tgeneB\t0\t-\r")

    /// The record of a GFF3 import at the root of a bundle (``AffectedResults/importedAGFF3OrGTFFile(_:)``).
    private func gff3Import(app: String = "Lungfish 2026.11.16 (14223)") -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = AffectedResults.RecordName.annotationTrackImport
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: ["format": .string("gff3")])
        return envelope
    }

    /// The rows the bundle's record shows, as the Inspector asks for them with the folder that holds the record.
    private func shown(_ envelope: ProvenanceEnvelope, in bundle: URL) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind, recordFolder: bundle).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds, [try kind("annotationBEDTrackOneLine")])
        XCTAssertEqual(row.firstBuild, 54, "4b37d5d59 (2026-02-07) split a BED file at \"\\n\" only")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks fed2e7ffe")
        XCTAssertEqual(row.fixCommit, "0c667ccef", "lane PA2's fix")
        XCTAssertEqual(row.sentence, "A BED file attached to this reference had Windows or old Mac line ends, and the version that "
            + "attached it read the file as one line, so its track may hold only the first feature, often with a wrong name or strand.")
        XCTAssertEqual(row.whatToDo, "Remove that track and attach the BED file again with this version, which keeps every feature.")
    }

    func testABundleWhoseRecordNamesAGFF3ImportShowsTheRowBesideItsOwn() throws {
        let crlf = try bundle("crlf", tracks: [(source: "/data/genes.gff3", stored: nil), (source: "/data/sites.bed", stored: crlfStrand)])
        XCTAssertEqual(
            shown(gff3Import(), in: crlf),
            ["ANNOT-IMPORT-SAME-SITE-DEDUP", "GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID", "MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES", rowID, "GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED"]
        )
        let cr = try bundle("cr", tracks: [(source: "/data/sites.BED", stored: crStrand)])
        XCTAssertTrue(shown(gff3Import(app: "Lungfish 2026.11.23 (15288)"), in: cr).contains(rowID), "lone CR, at 15288")
        let name = try bundle("bed4", tracks: [(source: "/data/sites.bed", stored: (column: "name", text: "geneA\r\nchr1\t200\t260\tgeneB\r\n"))])
        XCTAssertTrue(shown(gff3Import(), in: name).contains(rowID), "BED4 keeps the line end in the name")
    }

    func testACleanBundleOrABuildOutsideTheRangeShowsNoRow() throws {
        let lf = try bundle("lf", tracks: [(source: "/data/sites.bed", stored: nil)])
        XCTAssertFalse(shown(gff3Import(), in: lf).contains(rowID), "an LF BED file")
        let gff3 = try bundle("gff3", tracks: [(source: "/data/genes.gff3", stored: crlfStrand)])
        XCTAssertFalse(shown(gff3Import(), in: gff3).contains(rowID), "a GFF3 track is no BED track")
        let crlf = try bundle("crlf", tracks: [(source: "/data/sites.bed", stored: crlfStrand)])
        for app in ["Lungfish 2026.11.26 (17400)", "Lungfish 2026.11.23 (dev)"] {
            XCTAssertFalse(shown(gff3Import(app: app), in: crlf).contains(rowID), app)
        }
        XCTAssertEqual(AffectedResults.rows(for: gff3Import(), kind: .annotationTrackImport).map(\.backlogID).contains(rowID), false,
                       "no folder, no files read")
    }

    func testReadingTheBundleWritesNothing() throws {
        let crlf = try bundle("crlf", tracks: [(source: "/data/sites.bed", stored: crlfStrand)])
        func listing() throws -> [String] {
            try FileManager.default.subpathsOfDirectory(atPath: crlf.path).sorted().map { path in
                let attributes = try FileManager.default.attributesOfItem(atPath: crlf.appendingPathComponent(path).path)
                return "\(path) \(attributes[.size] ?? 0) \(attributes[.modificationDate] ?? "")"
            }
        }
        let before = try listing()
        XCTAssertTrue(shown(gff3Import(), in: crlf).contains(rowID))
        XCTAssertEqual(try listing(), before)
    }

    func testNoNewRowShowsOnTheGenotypingFluidigmOrDemultiplexKinds() {
        let kept: [AffectedResultKind] = [
            .genotypeCheckpointReuse, .ontFluidigmSampleSplit, .fastqDemultiplex, .fastqDemultiplexExactBareNames,
            .fastqDemultiplexExactBareFluidigm, .fastqDemultiplexOutputNamesCouldClash, .annotationTrackImport,
            .sequenceExtractionBundle, .geneiousReferenceImport,
        ]
        for kind in kept {
            for build in [54, 4192, 15288] {
                let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind).map(\.backlogID)
                XCTAssertFalse(ids.contains(rowID) || ids.contains(metadataRowID), "\(kind) at \(build)")
            }
        }
    }

    // MARK: - VARIANT-METADATA-IMPORT-COMMIT-IGNORED (ruling SV3 Q5)

    /// The app's sample metadata import could lose part or all of a file while the bundle's record listed it, until lane
    /// SV3's b8a3e8a85. A record cannot tell whether values were lost, so the row shows wherever the app's import step is.
    private let metadataRowID = "VARIANT-METADATA-IMPORT-COMMIT-IGNORED"

    /// A sample metadata import step as the app writes it (`VariantSampleMetadataImportService.swift:184-191`), or as the
    /// command line records it, with the build of the run that made it when it joined a standing record
    /// (`SampleMetadataImportRecordJoin.swift:68`).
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

    func testTheMetadataImportRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == metadataRowID }, metadataRowID)
        XCTAssertEqual(row.kinds, [try kind("variantSampleMetadataImport")])
        XCTAssertNil(row.firstBuild, "older than any build a row names (ruling SV3 Q5)")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks b8a3e8a85")
        XCTAssertEqual(row.fixCommit, "ac7e95a78", "lane SV3's fix")
        XCTAssertEqual(row.sentence, "A sample metadata import made in the app by an earlier version could save part of the file "
            + "or none of it while this record lists it as imported.")
        XCTAssertEqual(row.whatToDo, "Check the imported columns in the Inspector's Samples section against the file, and import "
            + "the file again if any value is missing.")
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(ids.firstIndex(of: metadataRowID), ids.firstIndex(of: rowID).map { $0 + 1 }, "after the CRLF BED row")
    }

    func testABundleRecordWithTheAppsImportStepOfAnAffectedBuildShowsTheRow() {
        var record = gff3Import()
        record.steps = [metadataImport(app: "Lungfish 2026.11.23 (15288)")]
        XCTAssertTrue(shown(record, in: root).contains(metadataRowID), "a step joined at 15288")
        record.steps = [metadataImport(app: "Lungfish 2026.11.21 (15190)")]
        XCTAssertTrue(shown(record, in: root).contains(metadataRowID), "a step joined at Stable 2026.11.21")
        record.steps = [metadataImport(app: nil)]
        XCTAssertTrue(shown(record, in: root).contains(metadataRowID), "a step with no build of its own reads the record's")
    }

    func testAFixedBuildTheCommandLineOrNoImportShowsNoMetadataRow() {
        var record = gff3Import()
        record.steps = [metadataImport(app: "Lungfish 2026.11.26 (17400)")]
        XCTAssertFalse(shown(record, in: root).contains(metadataRowID), "a step joined by a build with the fix")
        record.steps = [metadataImport(app: "Lungfish 2026.11.23 (dev)")]
        XCTAssertFalse(shown(record, in: root).contains(metadataRowID), "a step with no build number")
        record.steps = [metadataImport(app: "Lungfish 2026.11.23 (15288)", cli: true)]
        XCTAssertFalse(shown(record, in: root).contains(metadataRowID), "the command line's import")
        record.steps = []
        XCTAssertFalse(shown(record, in: root).contains(metadataRowID), "no import")
    }

    // MARK: - VARIANTS-DELETE-STALE-COUNT (ruling AFF9)

    /// From 073615a3b (8614) `lungfish-cli variants delete` left a track's manifest `variant_count` as it was, while the app's
    /// delete recounted it (review VDCNT), until 96fe4f04e. The kind is named where the stored count differs from a recount
    /// of the track's database, opened read only (ruling AFF9 item 4).
    private let staleCountRowID = "VARIANTS-DELETE-STALE-COUNT"

    /// A reference bundle with one variant track whose manifest says `stored` over a database of `rows` variants.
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

    /// The record a 2026.11.23 `lungfish-cli variants delete` wrote at the bundle's root in place of the standing one, with
    /// one step of the command line (`v2026.11.23:Sources/LungfishWorkflow/Variants/VariantDeletionMutationService.swift`).
    private func cliDelete(app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        let argv = ["lungfish-cli", "variants", "delete", "/p/B.lungfishref", "--variant-ids", "calls:9"]
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "Variant deletion"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = argv
        envelope.steps = [ProvenanceStep(
            toolName: "lungfish-cli", toolVersion: "2026.11.23", argv: argv, inputs: [], outputs: [], exitStatus: 0,
            wallTimeSeconds: 1, stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )]
        return envelope
    }

    func testTheStaleCountRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == staleCountRowID }, staleCountRowID)
        let stale = try kind("variantDeletionStaleCount")
        XCTAssertEqual(row.kinds, [stale])
        XCTAssertTrue(AffectedResults.referenceBundleKinds.contains(stale), "a reference bundle names it")
        XCTAssertEqual(row.firstBuild, 8614, "073615a3b added variants delete")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks 96fe4f04e")
        XCTAssertEqual(row.fixCommit, "96fe4f04e")
        XCTAssertEqual(row.sentence, "The variant count stored with this bundle is not the number of variants it holds, because an "
            + "earlier version kept the old count after a deletion with lungfish-cli, so the count shown here and by lungfish-cli "
            + "bundle info is wrong.")
        XCTAssertEqual(row.whatToDo, "Use the count the Variants tab shows, which counts the variants the bundle holds.")
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(ids.firstIndex(of: staleCountRowID), ids.firstIndex(of: metadataRowID).map { $0 + 1 }, "after the metadata row")
    }

    func testABundleWhoseCountADeleteLeftShowsTheRowAndOneThatAgreesNone() throws {
        let stale = try kind("variantDeletionStaleCount")
        let nine = try variantBundle("nine", stored: 9, rows: 8)
        XCTAssertTrue(AffectedResults.narrowerKinds(of: cliDelete(), beside: stale, recordFolder: nine).contains(stale))
        XCTAssertEqual(AffectedResults.rows(for: cliDelete(), kind: stale, recordFolder: nine).map(\.backlogID), [staleCountRowID])
        XCTAssertTrue(shown(gff3Import(), in: nine).contains(staleCountRowID), "beside a GFF3 import's rows")
        let emptied = try variantBundle("emptied", stored: 9, rows: 0)
        XCTAssertTrue(AffectedResults.narrowerKinds(of: cliDelete(), beside: stale, recordFolder: emptied).contains(stale), "Delete All")
        let eight = try variantBundle("eight", stored: 8, rows: 8)
        XCTAssertEqual(AffectedResults.narrowerKinds(of: cliDelete(), beside: stale, recordFolder: eight), [], "counts agree")
        XCTAssertFalse(shown(gff3Import(), in: eight).contains(staleCountRowID))
        let none = try variantBundle("no-count", stored: nil, rows: 8)
        XCTAssertFalse(shown(gff3Import(), in: none).contains(staleCountRowID), "no stored count")
        let built = try variantBundle("built-from-gz", stored: 0, rows: 8)
        XCTAssertFalse(shown(gff3Import(), in: built).contains(staleCountRowID), "a count below the rows is no delete")
        XCTAssertFalse(shown(gff3Import(app: "Lungfish 2026.11.26 (17400)"), in: nine).contains(staleCountRowID), "a fixed build")
    }

    // MARK: - VCF-GZ-BUNDLE-CREATE-ZERO-COUNT (ruling VCFGZ Q5)

    /// From 09f25cd62 (43) `bundle create` counted a variant file as UTF-8 text, so a `.vcf.gz` stored `variant_count` 0 over
    /// a database of all its records. The kind is named where a `bundle create` record names a gzipped VCF and a track
    /// stores 0 over a database of one or more rows.
    private let gzipZeroRowID = "VCF-GZ-BUNDLE-CREATE-ZERO-COUNT"

    /// The record `lungfish-cli bundle create` writes at the bundle's root over the builder's (`BundleCreateSubcommand.swift`),
    /// its root and step `lungfish bundle create`, naming `--variant`.
    private func bundleCreate(variant: String = "/data/x.vcf.gz", app: String = "Lungfish 2026.11.23 (15288)") -> ProvenanceEnvelope {
        let argv = ["lungfish-cli", "bundle", "create", "--fasta", "/data/genome.fasta", "--name", "B", "--output-dir", "/p",
                    "--variant", variant]
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish bundle create"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = argv
        var step = ProvenanceStep(
            toolName: "lungfish bundle create", toolVersion: app, argv: argv, inputs: [], outputs: [], exitStatus: 0,
            wallTimeSeconds: 1, stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )
        step.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.steps = [step]
        return envelope
    }

    func testTheGzipZeroCountRowNamesItsKindBuildsAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == gzipZeroRowID }, gzipZeroRowID)
        let zero = try kind("bundleCreateGzipVariantZeroCount")
        XCTAssertEqual(row.kinds, [zero])
        XCTAssertTrue(AffectedResults.referenceBundleKinds.contains(zero), "a reference bundle names it")
        XCTAssertEqual(row.firstBuild, 43, "09f25cd62 counted a variant file as UTF-8 text")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertNotNil(AffectedResults.fixCommitBuilds[row.fixCommit], "the lane's fix commit names its build")
        XCTAssertEqual(row.sentence, "The version that made this bundle stored a variant count of 0 for a track it read from a "
            + "gzipped VCF, so lungfish-cli bundle info shows 0 and the Inspector shows no count, though the track holds all its "
            + "variants.")
        XCTAssertEqual(row.whatToDo, "Use the count the Variants tab shows, which counts the variants the track holds, or make the "
            + "bundle again with this version.")
    }

    func testABundleCreateOfAGzippedVCFThatStoredZeroShowsTheRowAndNoOtherBundleDoes() throws {
        let zero = try kind("bundleCreateGzipVariantZeroCount")
        let stale = try kind("variantDeletionStaleCount")
        let gz = try variantBundle("gz", stored: 0, rows: 9)
        let kinds = AffectedResults.narrowerKinds(of: bundleCreate(), beside: zero, recordFolder: gz)
        XCTAssertTrue(kinds.contains(zero), "\(kinds)")
        XCTAssertFalse(kinds.contains(stale), "a count below the rows is no delete")
        XCTAssertEqual(AffectedResults.rows(for: bundleCreate(), kind: zero, recordFolder: gz).map(\.backlogID), [gzipZeroRowID])
        var builderRoot = bundleCreate(variant: "/data/x.VCF.BGZ")
        builderRoot.workflowName = "NativeBundleBuilder.build"
        builderRoot.steps = []
        XCTAssertTrue(AffectedResults.narrowerKinds(of: builderRoot, beside: zero, recordFolder: gz).contains(zero), "the builder's root")
        let nine = try variantBundle("gz-nine", stored: 9, rows: 9)
        XCTAssertEqual(AffectedResults.narrowerKinds(of: bundleCreate(), beside: zero, recordFolder: nine), [], "9 over 9")
        XCTAssertEqual(AffectedResults.narrowerKinds(of: bundleCreate(variant: "/data/x.vcf"), beside: zero, recordFolder: gz), [],
                       "a plain VCF")
        XCTAssertEqual(AffectedResults.narrowerKinds(of: cliDelete(), beside: zero, recordFolder: gz), [], "no bundle create")
        let vdcnt = try variantBundle("vdcnt", stored: 9, rows: 8)
        let deleted = AffectedResults.narrowerKinds(of: cliDelete(), beside: stale, recordFolder: vdcnt)
        XCTAssertTrue(deleted.contains(stale), "the VDCNT bundle")
        XCTAssertFalse(deleted.contains(zero), "the VDCNT bundle shows only its own sentence")
        let later = bundleCreate(app: "Lungfish 2026.11.26 (17400)")
        XCTAssertEqual(AffectedResults.rows(for: later, kind: zero, recordFolder: gz).map(\.backlogID), [], "a build with the fix")
    }
}
