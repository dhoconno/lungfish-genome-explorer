// ProvenanceInspectorLooseFASTQAffectedTests.swift - A loose FASTQ file reads the kind its sidecar record names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-LOOSE-FASTQ-NO-AFFECTED-SENTENCE (lane X5-3). `lungfish extract reads -o <file>.fastq` writes a loose file with
// its record beside it, and the sidebar gives such a file the type `.sequence` (`SidebarViewController.swift:2143-2144`).
// The Inspector read a record's kind only for a FASTQ bundle, a folder or an untyped item
// (`ProvenanceInspectorViewModel+Affected.swift:53-55`), so the file showed no EXTRACT-SCAN-EXTENDED-ID sentence. Each case
// drives `load(item:)` with the file and its sidecar on disk. Only the extraction kind is read on a loose file, so a record
// of another kind, such as a demultiplex run's, shows no row there that it did not show before.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorLooseFASTQAffectedTests: XCTestCase {
    private let extractionRow = "EXTRACT-SCAN-EXTENDED-ID"

    func testALooseFASTQOfATaxTriageExtractionShowsTheExtractionSentence() async throws {
        let fastq = try looseFASTQ(record: "lungfish extract reads", options: ["tool": .string("taxtriage")])
        let warnings = try await affectedWarnings(fastq)
        let words = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == extractionRow }).words
        XCTAssertTrue(warnings.contains(words), "the record names an extraction of a TaxTriage sample: \(warnings)")
    }

    func testLooseKraken2AppFASTQReadsTheSelectionFromItsOwnSidecar() async throws {
        let fastq = try looseFASTQ(record: "lungfish app classifier read extraction", options: [
            "tool": .string("kraken2"),
            "selections": .array([.dictionary(["sample": .string("S2"), "taxIds": .array([.integer(42)])])]),
        ], app: "Lungfish 2026.12.7 (18697)")
        let warnings = try await affectedWarnings(fastq)
        let cell = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "KRAKEN2-CELL-ACTION-EXTRACTION" })
        let message = "Kraken 2 could use the previous selection if a filter hid your choice from the chart or saved BLAST results "
            + "or if you used a cell’s Extract Reads accessibility action with other rows selected, even without filters. "
            + cell.whatToDo
        XCTAssertEqual(warnings, [message])
    }

    func testALooseFASTQOfAnotherExtractionOrAnotherRunShowsNoRow() async throws {
        let kraken = try looseFASTQ(record: "lungfish extract reads", options: ["tool": .string("kraken2")])
        let kept = try await affectedWarnings(kraken)
        XCTAssertEqual(kept, [], "the row speaks of TaxTriage extractions only")
        let demux = try looseFASTQ(record: "lungfish fastq demultiplex", options: ["engine": .string("exact-bare")])
        let demuxWarnings = try await affectedWarnings(demux)
        XCTAssertEqual(demuxWarnings, [], "a loose file reads the extraction kind alone")
    }

    /// GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN (lane AFF8). A loose GenBank file reads the convert kind of its record too
    /// (`ProvenanceInspectorViewModel+Affected.swift:61`). The input is gone, so the output's `join(20,1)` decides.
    func testALooseGenBankFileTakesTheCircularRecordKindOfAnOldConvert() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-loose-genbank")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let genBank = folder.appendingPathComponent("ring-out.gb")
        try Data(("LOCUS       ring                      20 bp    DNA     linear   SYN 04-DEC-2026\n"
            + "FEATURES             Location/Qualifiers\n     misc_feature    join(20,1)\n"
            + "ORIGIN\n        1 acgtacgtac ggttaaccgg\n//\n").utf8).write(to: genBank)
        var envelope = ProvenanceEnvelope.fixture(workflowName: "lungfish convert", argv: ["lungfish-cli", "convert"])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.23 (15288)")
        envelope.options = ProvenanceOptions(explicit: [
            "inputFormat": .string("gb"), "toFormat": .string("genbank"), "includeAnnotations": .boolean(true),
        ])
        envelope.files = [
            ProvenanceFileDescriptor(
                path: folder.appendingPathComponent("gone.gb").path, checksumSHA256: nil, fileSize: 1, format: nil, role: .input
            ),
            ProvenanceFileDescriptor(path: genBank.path, checksumSHA256: nil, fileSize: 1, format: nil, role: .output),
        ]
        let item = ProvenanceInspectableItem(
            url: genBank, sidebarType: .sequence, contentMode: .fastq, displayName: genBank.lastPathComponent
        )
        XCTAssertEqual(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope),
                       .genBankExportCircularRecord, "a loose GenBank file reads the convert kind of its record")
    }

    /// A loose `reads.fastq` with, beside it, a completed record of `workflow` with `options` and the given build.
    private func looseFASTQ(
        record workflow: String, options: [String: ParameterValue], app: String = "Lungfish 2026.11.7 (12972)"
    ) throws -> URL {
        let folder = try TestTempDirectory.make(prefix: "affected-loose-fastq")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let fastq = folder.appendingPathComponent("reads.fastq")
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: fastq)
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: workflow, argv: ["lungfish-cli"] + workflow.split(separator: " ").dropFirst().map(String.init)
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: options)
        // This test selects an actual file. Replace the fixture's placeholder digest at every output site.
        let output = try ProvenanceFileDescriptor.file(url: fastq, format: .fastq, role: .output)
        envelope.files = envelope.files.filter { $0.role != .output } + [output]
        envelope.output = output
        envelope.outputs = [output]
        envelope.steps[0].outputs = [output]
        try ProvenanceJSON.encoder.encode(envelope).write(to: ProvenanceRecorder.fileSidecarURL(for: fastq))
        return fastq
    }

    /// The Warnings under the title of an affected result that a lookup of the loose file shows.
    private func affectedWarnings(_ fastq: URL) async throws -> [String] {
        let model = ProvenanceInspectorViewModel()
        model.load(item: ProvenanceInspectableItem(
            url: fastq, sidebarType: .sequence, contentMode: .fastq, displayName: fastq.lastPathComponent
        ))
        let finished = await waitUntil(budget: .lookup, pollInterval: .milliseconds(5)) { !model.isLoading }
        XCTAssertTrue(finished, "the lookup ends")
        XCTAssertNotNil(model.resolvedEnvelope, "the lookup found the sidecar beside the file")
        return model.warnings.filter { $0.title == ProvenanceInspectorViewModel.affectedResultsWarningTitle }.map(\.message)
    }
}
