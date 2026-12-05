// ProvenanceInspectorMovedFASTARunSampleTests.swift - A sample of a moved FASTA run reads the definition its run kept
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3A-6 row 2 (AFFECTED-MOVED-FASTA-RUN-SAMPLE-NO-KEPT-COPY). A FASTA-input demultiplexing run writes a
// record in each sample bundle (`FastqCommand.swift:557-573`), one folder below the run folder, where the run keeps its
// definition (`FastqCommand.swift:392`). The lookup read the copy only beside the record, so a sample of a run moved since
// it ran showed the plain kind and not the narrower row.

import XCTest
import LungfishCore
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorMovedFASTARunSampleTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("affected-moved-fasta-run-\(UUID().uuidString)", isDirectory: true)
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

    /// The run folder as it was named when the run ended, gone since the move.
    private var ranIn: URL { root.appendingPathComponent("project-before-the-move.lungfish/demux-run", isDirectory: true) }

    /// The project the run folder was moved into.
    private var project: URL { root.appendingPathComponent("moved.lungfish", isDirectory: true) }

    /// A sample bundle of a FASTA-input Cutadapt run of Preview 2026.11.11, moved since the run into `project`. Its record
    /// names the definition `plate.csv` in the run folder `ranIn`, as `FastqCommand.swift` records it. The run folder keeps
    /// the copy only when `keepsCopy` is true.
    private func movedSampleBundle(keepsCopy: Bool) throws -> URL {
        let runFolder = project.appendingPathComponent("Imports/demux-run", isDirectory: true)
        let sample = runFolder.appendingPathComponent("BC1.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        if keepsCopy { try writeSaturatedDefinition(to: runFolder.appendingPathComponent("plate.csv")) }
        let kitPath = ranIn.appendingPathComponent("plate.csv").path
        var record = ProvenanceEnvelope.fixture()
        record.workflowName = AffectedResults.RecordName.fastqDemultiplex
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.11 (13672)")
        record.options = ProvenanceOptions(explicit: [
            "kit": .string(kitPath), "resolvedKit": .string("custom-plate"),
            "customBarcodeKit": .file(URL(fileURLWithPath: kitPath)), "output": .file(ranIn),
            "engine": .string("cutadapt"), "errorRate": .number(0.15), "location": .string("bothends"),
        ])
        try ProvenanceWriter(signingProvider: nil).write(record, to: sample)
        return sample
    }

    /// The affected rows the Inspector shows after its lookup of the sample bundle `bundle`, read from the files on disk.
    private func shownRows(_ bundle: URL) async throws -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(url: bundle, sidebarType: .fastqBundle, contentMode: .fastq,
                                                   displayName: bundle.lastPathComponent))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertEqual(model.resolvedSidecarURL?.deletingLastPathComponent().standardizedFileURL.path,
                       bundle.standardizedFileURL.path, "the lookup finds the sample's own record")
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }

    private func saturatedKitWords() throws -> String {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "DEMUX-FLOOR-SATURATED-KIT" }).words
    }

    /// The defect. The sample's record sits one folder below the copy the run kept, and the lookup read only its own folder.
    func testASampleOfAMovedFASTARunReadsTheCopyItsRunFolderKept() async throws {
        let sample = try movedSampleBundle(keepsCopy: true)
        let shown = try await shownRows(sample)
        XCTAssertTrue(shown.contains(try saturatedKitWords()),
                      "the copy in the run folder names the kit the floor cannot judge, found \(shown)")
    }

    /// A run folder that kept no copy keeps the plain kind, and a file of that name above the project is never read.
    func testASampleWhoseRunKeptNoCopyKeepsThePlainKindAndTheClimbStopsAtTheProject() async throws {
        let sample = try movedSampleBundle(keepsCopy: false)
        try writeSaturatedDefinition(to: root.appendingPathComponent("plate.csv"))
        let shown = try await shownRows(sample)
        XCTAssertFalse(shown.contains(try saturatedKitWords()), "found \(shown)")
        XCTAssertFalse(shown.isEmpty, "the plain kind keeps its rows")
    }
}
