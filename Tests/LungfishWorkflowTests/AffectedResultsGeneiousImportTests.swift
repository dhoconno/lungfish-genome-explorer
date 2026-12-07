// AffectedResultsGeneiousImportTests.swift - The affected row of Geneious imports whose features sat one base to the right
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF of backlog zero (2026-11-29, `docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). BIO rated
/// GENEIOUS-XML-INTERVAL-PLUS-ONE S1 (G1-BIO should-fix 1). From 60f757373 (build 1695), the first build of
/// v0.4.0-alpha.6, to Preview 2026.11.23 (15288), a reference bundle decoded from a Geneious XML document stored each feature
/// read from the XML one base to the right. A standalone reference file of an export was imported as it stood. Both routes
/// name the bundle's record `Geneious Import` and the export's file in `source_relative_path`
/// (`GeneiousImportCollectionService.swift:159-164,203-208`). The tests name the kind by its raw value, so they build at the
/// lane's base, where the kind does not exist.
final class AffectedResultsGeneiousImportTests: XCTestCase {
    private static let geneiousID = "GENEIOUS-XML-INTERVAL-PLUS-ONE"

    private func geneiousKind() throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: "geneiousReferenceImport"), "the kind of a decoded Geneious import")
    }

    /// The record a Geneious import leaves at the root of a reference bundle, for the export's file `sourceRelativePath`.
    private func importRecord(
        _ appVersion: String = "Lungfish 2026.11.23 (15288)", sourceRelativePath: String? = "Example.geneious"
    ) -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(
            workflowName: "Geneious Import", toolName: "Geneious Import",
            argv: ["lungfish-cli", "import", "geneious", "/data/Export.geneious", "--project", "/Project"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        var explicit: [String: ParameterValue] = ["source": .file(URL(fileURLWithPath: "/data/Export.geneious"))]
        if let sourceRelativePath { explicit["source_relative_path"] = .string(sourceRelativePath) }
        record.options = ProvenanceOptions(explicit: explicit)
        return record
    }

    /// The rows a reference bundle whose record is `envelope` shows, as the Inspector asks for the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheGeneiousRowNamesItsKindBuildsWordsAndFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.geneiousID })
        XCTAssertEqual(row.kinds, [try geneiousKind()])
        XCTAssertEqual(row.firstBuild, 1695, "60f757373, the first build of v0.4.0-alpha.6")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "66cdd0421", "G1's fix")
        XCTAssertEqual(
            row.sentence,
            "Features imported from Geneious files with version 2026.11.23 or earlier can sit one base to the right."
        )
        XCTAssertEqual(row.whatToDo, "Import the Geneious file again with this version.")
    }

    func testABundleDecodedFromAGeneiousDocumentNamesTheKind() throws {
        let kind = try geneiousKind()
        for path in ["Example.geneious", "Folder/Plasmids.GENEIOUS", "Export/document.xml"] {
            XCTAssertEqual(AffectedResults.kind(of: importRecord(sourceRelativePath: path)), kind, path)
        }
    }

    func testAStandaloneReferenceAndTheCollectionRecordNameNoKind() {
        for path in ["refs/reference.fa", "genome.gb", "notes.geneious.txt", " "] {
            XCTAssertNil(AffectedResults.kind(of: importRecord(sourceRelativePath: path)), path)
        }
        XCTAssertNil(AffectedResults.kind(of: importRecord(sourceRelativePath: nil)), "the collection folder's record")
    }

    func testARecordOfPreview20261123ShowsTheRowAndALaterBuildDoesNot() throws {
        // GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE (lane C-CLIP-AFF) holds every build to Preview 2026.11.25, last in table order.
        let packed = "GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE"
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.23 (15288)")), [Self.geneiousID, packed], "Preview 2026.11.23")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.22 (15276)")), [Self.geneiousID, packed], "Preview 2026.11.22")
        // GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN (lane X5-3) holds the same records up to Stable 2026.11.21, in table order.
        let both = ["GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN", Self.geneiousID, packed]
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.21 (15190)")), both, "Stable 2026.11.21")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.8.1 (4192)")), both, "the oldest release a row names")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.23 (dev)")), [], "a dev build")
        XCTAssertEqual(shown(importRecord(sourceRelativePath: "refs/reference.fa")), [], "a standalone reference")
        let kind = try geneiousKind()
        func held(_ build: Int) -> Bool {
            AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind).contains {
                $0.backlogID == Self.geneiousID
            }
        }
        XCTAssertTrue(held(15288))
        XCTAssertFalse(held(15289), "the first build after Preview 2026.11.23")
        XCTAssertTrue(held(1695))
        XCTAssertFalse(held(1694), "a build before 60f757373")
    }

    func testOnlyTheGeneiousKindShowsTheRow() throws {
        let geneious = try geneiousKind()
        for kind in AffectedResultKind.allCases where kind != geneious {
            let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (15288)", kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(Self.geneiousID), "\(kind)")
        }
    }

    /// The writer: the rehydrator gives a bundle's record the import's name and the export's file, for both routes.
    func testTheRecordTheRehydratorWritesNamesTheKindOfTheDecodedRouteOnly() throws {
        let kind = try geneiousKind()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-geneious-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func rehydrated(_ sourceRelativePath: String) throws -> ProvenanceEnvelope? {
            let bundle = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            _ = try ProvenanceWriter(signingProvider: nil).write(
                ProvenanceEnvelope.fixture(workflowName: "reference.import", toolName: "ReferenceBundleImportService"),
                to: bundle
            )
            let source = root.appendingPathComponent("Export.geneious")
            try ReferenceBundleImportProvenanceRehydrator.rehydrateSidecar(
                bundleURL: bundle, durableSourceURL: source, sourceRelativePath: sourceRelativePath,
                context: ReferenceBundleImportProvenanceContext(
                    workflowName: "Geneious Import", replayCommand: ["lungfish-cli", "import", "geneious", source.path],
                    options: ProvenanceOptions(explicit: ["source": .file(source)])
                )
            )
            return try ProvenanceEnvelopeReader.load(from: bundle)
        }
        let decoded = try XCTUnwrap(try rehydrated("Example.geneious"))
        XCTAssertEqual(AffectedResults.kind(of: decoded), kind)
        let standalone = try XCTUnwrap(try rehydrated("refs/reference.fa"))
        XCTAssertNil(AffectedResults.kind(of: standalone))
    }
}
