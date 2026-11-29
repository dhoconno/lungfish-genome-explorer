// ProvenanceInspectorMovedDemuxRecordTests.swift - A moved demultiplexing result still names a kit the floor cannot judge
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W2-6 row 2 (DEMUX-SATURATED-KIT-ROW-NEEDS-DEFINITION-FILE, ARCH ruling). Since a2dcd689f a run keeps
// the definition it read in its result folder, beside its record, and the record names that copy by an absolute path. A
// project moved since the run names a path that is gone, so the lookup reads the copy of that file name beside the record.

import XCTest
import LungfishCore
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorMovedDemuxRecordTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-moved-demux-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// 192 four-base barcodes, which hold 0.75 of all reads by chance at error 0.15 (`AffectedResultsDEMUXSATKITTests`).
    private func writeSaturatedDefinition(to url: URL) throws {
        let letters = Array("ACGT")
        let rows = (0..<192).map { value in
            "BC\(value + 1)," + String((0..<4).map { letters[(value >> (2 * (3 - $0))) & 3] })
        }
        try (["id,sequence"] + rows).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// The folder the run wrote, as it was named when the run ended.
    private var ranIn: URL { root.appendingPathComponent("project-before-the-move/demux-run", isDirectory: true) }

    /// A run folder, moved since the run, that holds the record of a Cutadapt run of Preview 2026.11.11 and the definition
    /// `plate.csv` beside it. The record names the definition at `kitPath` and the result folder `ranIn`, as
    /// `FastqCommand.swift` records them.
    private func movedRunFolder(kitPath: String) throws -> URL {
        let folder = root.appendingPathComponent("moved/demux-run", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeSaturatedDefinition(to: folder.appendingPathComponent("plate.csv"))
        var record = ProvenanceEnvelope.fixture()
        record.workflowName = AffectedResults.RecordName.fastqDemultiplex
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.11 (13672)")
        record.options = ProvenanceOptions(explicit: [
            "kit": .string(kitPath), "resolvedKit": .string("custom-plate"),
            "customBarcodeKit": .file(URL(fileURLWithPath: kitPath)), "output": .file(ranIn),
            "engine": .string("cutadapt"), "errorRate": .number(0.15), "location": .string("bothends"),
        ])
        try ProvenanceWriter(signingProvider: nil).write(record, to: folder)
        return folder
    }

    /// The affected rows the Inspector shows after its lookup of `folder`, read from the record on disk.
    private func shownRows(_ folder: URL) async throws -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(url: folder, sidebarType: .folder, contentMode: .fastq,
                                                   displayName: "demux-run"))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup finds the record")
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }

    private func saturatedKitWords() throws -> String {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "DEMUX-FLOOR-SATURATED-KIT" }).words
    }

    func testAMovedRunFolderReadsTheKeptCopyBesideItsRecord() async throws {
        let folder = try movedRunFolder(kitPath: ranIn.appendingPathComponent("plate.csv").path)
        let shown = try await shownRows(folder)
        XCTAssertTrue(shown.contains(try saturatedKitWords()),
                      "the copy beside the record names the kit the floor cannot judge, found \(shown)")
    }

    func testARecordMadeBeforeTheKeptCopyKeepsThePlainKind() async throws {
        // Before a2dcd689f the record named the person's own file outside its result folder and the run kept no copy, so
        // a file of that name beside the record is not the definition the run read.
        let folder = try movedRunFolder(kitPath: root.appendingPathComponent("definitions-gone/plate.csv").path)
        let shown = try await shownRows(folder)
        XCTAssertFalse(shown.contains(try saturatedKitWords()), "found \(shown)")
        XCTAssertFalse(shown.isEmpty, "the plain kind keeps its rows")
    }
}
