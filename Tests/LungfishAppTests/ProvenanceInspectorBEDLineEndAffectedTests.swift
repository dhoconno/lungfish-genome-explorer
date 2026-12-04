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
}
