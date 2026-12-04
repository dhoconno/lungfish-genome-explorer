// SequenceExportCircularProjectSequenceProbeTests.swift - probe PRB4: a circular GenBank record and a project's native sequence
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe PRB4 (backlog zero 2026-11-29, GENBANK-EXPORT-CIRCULAR-PROJECT-SEQUENCE), a pin: UNREACHABLE.
//
// `SequenceExportSourceResolver.swift:73-74` builds a native project sequence's export snapshot from
// `ProjectHydrationSnapshot`, which holds no topology, so that branch writes a linear LOCUS. No route in `Sources` puts
// a GenBank record into a project's native store:
// - The app imports a GenBank file as a `.lungfishref` reference bundle (`MainSplitViewController+FASTQImport.swift:67`,
//   `ReferenceBundleImportService.isStandaloneReferenceSource`), or `ImportService.importFiles` copies the file into
//   the project folder, where it opens as a GenBank document (the open-document branch, `:110-111`).
// - The store's one sequence writer, `ProjectFile.addSequence`, is called only by `DocumentManager.addSequenceToProject`,
//   which nothing in `Sources` calls. Its one annotation writer, `ProjectFile.addAnnotation(to:...)`, takes one range
//   and nothing in `Sources` calls it, so neither `16..5` nor `20^1` (two parts each) can reach a project document.
// The first test pins the import route, the second is the control (the open document through the resolver), and the
// third pins what the project branch writes for a circular sequence the only writer stores: a linear LOCUS and no
// feature. If a route ever stores GenBank features natively, the third test is where `20^1` must not print
// `join(20,1)`.

import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class SequenceExportCircularProjectSequenceProbeTests: XCTestCase {
    private static let circularRecord = """
        LOCUS       circA                     20 bp    DNA     circular SYN 01-JAN-2026
        DEFINITION  Synthetic circular record for the feature line rule.
        FEATURES             Location/Qualifiers
             misc_feature    16..5
             misc_feature    20^1
        ORIGIN
                1 acgtacgtac ggttaaccgg
        //

        """

    /// A GenBank file the app imports becomes a reference bundle, so it never reaches the project's native store.
    func testTheAppsGenBankImportRoutesToAReferenceBundleNotTheProjectStore() throws {
        let root = try TestTempDirectory.make(prefix: "prb4-import")
        defer { TestTempDirectory.cleanup(root) }
        let url = try write(Self.circularRecord, in: root)
        XCTAssertTrue(ReferenceBundleImportService.isStandaloneReferenceSource(url))
    }

    /// Control: the open GenBank document, through the resolver and the staging, keeps the circular LOCUS and prints
    /// both origin locations as read.
    func testTheOpenGenBankDocumentExportsCircularWithItsOriginLocationsAsRead() async throws {
        let root = try TestTempDirectory.make(prefix: "prb4-open")
        defer { TestTempDirectory.cleanup(root) }
        let url = try write(Self.circularRecord, in: root)
        let records = try GenBankReader(url: url).readAllSync()
        let document = LoadedDocument(url: url, type: .genbank)
        document.sequences = records.map(\.sequence)
        document.annotations = records.flatMap(\.annotations)
        let session = ProjectSession()
        session.registerDocument(document)

        let sources = try await SequenceExportSourceResolver.capture(
            items: [], session: session, currentDocument: document).resolve()
        XCTAssertEqual(sources.map(\.metadata.kind), [.openDocument])
        let text = try staged(XCTUnwrap(sources.first?.document))
        print("PRB4 open-document route:\n\(text)")
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.first?.contains(" circular") ?? false, text)
        XCTAssertTrue(lines.contains("     misc_feature    16..5"), text)
        XCTAssertTrue(lines.contains("     misc_feature    20^1"), text)
        XCTAssertFalse(text.contains("join("), text)
    }

    /// GENBANK-EXPORT-CIRCULAR-PROJECT-SEQUENCE: the project branch writes a circular sequence that the only writer
    /// stores with a linear LOCUS, because `ProjectHydrationSnapshot` holds no topology, and with no feature, because
    /// nothing stores the record's features. A pin of today's output, not a wanted result.
    func testTheProjectBranchWritesAStoredCircularSequenceLinearWithNoFeature() async throws {
        let root = try TestTempDirectory.make(prefix: "prb4-project")
        let session = ProjectSession()
        defer { session.closeProject(); TestTempDirectory.cleanup(root) }
        let records = try GenBankReader(url: write(Self.circularRecord, in: root)).readAllSync()
        let circular = try XCTUnwrap(records.first?.sequence)
        XCTAssertTrue(circular.isCircular, "the reader marks the record circular")
        let projectURL = root.appendingPathComponent("prb4.lungfish")
        do {
            let project = try ProjectFile.create(at: projectURL, name: "prb4")
            _ = try project.addSequence(circular)
            try project.save()
        }
        _ = try await session.openProjectAsync(at: projectURL)
        let native = try XCTUnwrap(session.documents.first)
        XCTAssertNotNil(native.projectSequenceID)

        let sources = try await SequenceExportSourceResolver.capture(
            items: [], session: session, currentDocument: native).resolve()
        XCTAssertEqual(sources.map(\.metadata.kind), [.nativeProjectSequence])
        let snapshot = try XCTUnwrap(sources.first?.document)
        XCTAssertEqual(snapshot.sequences.map { $0.asString() }, ["ACGTACGTACGGTTAACCGG"])
        XCTAssertEqual(snapshot.annotations.count, 0)
        let text = staged(snapshot)
        print("PRB4 project route:\n\(text)")
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.first?.contains(" linear") ?? false, text)
        XCTAssertFalse(text.contains("misc_feature"), text)
        XCTAssertFalse(text.contains("join("), text)
    }

    private func write(_ record: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent("in.gb")
        try record.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The GenBank text `SequenceExportStaging` writes for `snapshot`.
    private func staged(_ snapshot: SequenceExportDocumentSnapshot) -> String {
        let formatter = GenBankWriter(url: URL(fileURLWithPath: "/dev/null"))
        return SequenceExportStaging.genBankRecords(snapshot, date: "01-JAN-2026").map(formatter.format).joined()
    }
}
