// FastqIngestKeepsExtractionRecordTests.swift - An in-place ingest keeps the extraction record of the file it replaces
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// S1 sweep lane RECORDS, PAIRING-RECORD-LOST (BIO review of PAIRING, backlog 1). The record that stands in a taxa
// collection's folder is the root record, and `fastq ingest` merged it and never read the per-file record that the
// extraction wrote beside the file. `--delete-originals` then removed that record with the original, so the folder lost
// the source FASTQ's name and digest, `resolvedTaxIds`, `sourceFiles` and the per-taxon count. `writeRecord` now adds the
// steps of the input's own record to the run before the merge, when that record is not the one the merge took. The pin
// calls the writer the pipeline calls after its tools, as `AffectedResultsIngestAndRiboRecordTests` does, so no tool
// runs and no number changes.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishCLI

final class FastqIngestKeepsExtractionRecordTests: XCTestCase {

    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ingest-keeps-extraction").resolvingSymlinksInPath()
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The defect. A folder with a root record and the extraction's record of the input: after the ingest the merged record
    /// names the source FASTQ with its digest and holds the extraction's options, and the root keeps its own name and the
    /// ingest stays the last step.
    func testTheMergedRecordHoldsTheFactsOfTheInputsExtractionRecord() async throws {
        let source = root.appendingPathComponent("SRR12486983.fastq.gz")
        try Data("the reads the extraction read".utf8).write(to: source)
        let sourceRecord = ProvenanceRecorder.fileRecord(url: source, format: .fastq, role: .input)
        let input = root.appendingPathComponent("HSV-1_taxid10298.fastq")
        try Data(ReadSetFixtures.fastq((1...4).map { "frag\($0)/1" }).utf8).write(to: input)
        try await writeStandingRootRecord(in: root)
        try await writeExtractionRecord(of: input, source: source)
        let ownRecord = ProvenanceRecorder.fileSidecarURL(for: input)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ownRecord.path), "the extraction's record stands beside the file")

        let merged = try await ingestRecord(input: input)

        XCTAssertEqual(merged.workflowName, "lungfish extract taxa-collection", "the root record keeps its name")
        XCTAssertEqual(merged.steps.last?.toolName, "FASTQIngestionPipeline", "the ingest is the last step")
        let extraction = merged.steps.filter { $0.toolName == "TaxonomyExtractionPipeline" }
        XCTAssertEqual(extraction.count, 1, "the extraction's step is in the merged record")
        XCTAssertTrue(
            merged.steps.flatMap(\.inputs).contains {
                URL(fileURLWithPath: $0.path).lastPathComponent == "SRR12486983.fastq.gz"
                    && $0.checksumSHA256 == sourceRecord.sha256
            },
            "the source FASTQ with its digest"
        )
        let facts = extraction.first?.resolvedOptions
        XCTAssertEqual(facts?["resolvedTaxIds"], .array([.integer(10298), .integer(10299)]))
        XCTAssertEqual(facts?["extractedReads"], .integer(8), "the per-taxon count")
        guard case .array(let sourceFiles)? = facts?["sourceFiles"] else {
            return XCTFail("the extraction's sourceFiles are not in the merged record")
        }
        XCTAssertEqual(
            sourceFiles.compactMap(\.stringValue).map { URL(fileURLWithPath: $0).lastPathComponent },
            ["SRR12486983.fastq.gz"]
        )

        // A record that was read goes with its original (BIO review of RECORDS, SF1).
        try ingestRun(input: input).retireSidecars(of: input)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ownRecord.path), "a record that was read goes with its original")
    }

    /// Guard. A folder with a root record and no record of the input's own merges as before: the ingest is the one step added.
    func testAFolderWithNoRecordOfTheInputsOwnMergesAsBefore() async throws {
        let input = root.appendingPathComponent("HSV-1_taxid10298.fastq")
        try Data(ReadSetFixtures.fastq((1...4).map { "frag\($0)/1" }).utf8).write(to: input)
        try await writeStandingRootRecord(in: root)
        let standing = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: root))

        let merged = try await ingestRecord(input: input)

        XCTAssertEqual(merged.workflowName, "lungfish extract taxa-collection")
        XCTAssertEqual(merged.steps.count, standing.steps.count + 1)
        XCTAssertEqual(merged.steps.last?.toolName, "FASTQIngestionPipeline")
    }

    /// RECORDS-CARRIED-STEP-OUTPUT-PATH (backlog zero lane W4-6). With `--delete-originals` the input is gone when the run ends, so the
    /// record must name no output that is gone. The folder's own steps are rewritten to the ingested file, and the step carried from the
    /// input's own record is the extraction's, whose output is the input. It went through no rewrite and named the removed file, with the
    /// removed file's digest (ARCH ruling on the row). Every output of every step exists after the original goes, and the extraction's step
    /// names the ingested file with its digest, as the folder's own steps do.
    func testAfterDeleteOriginalsEveryOutputAStepNamesExists() async throws {
        let source = root.appendingPathComponent("SRR12486983.fastq.gz")
        try Data("the reads the extraction read".utf8).write(to: source)
        let input = root.appendingPathComponent("HSV-1_taxid10298.fastq")
        try Data(ReadSetFixtures.fastq((1...4).map { "frag\($0)/1" }).utf8).write(to: input)
        try await writeStandingRootRecord(in: root)
        try await writeExtractionRecord(of: input, source: source)

        let merged = try await ingestRecord(input: input, deleteOriginals: true)
        // Step 6 of the run, which `writeRecord` leaves to `ingest`. The record is written first, and the original goes after it.
        try FileManager.default.removeItem(at: input)

        for step in merged.steps {
            for output in step.outputs {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: output.path),
                    "\(step.toolName) names \(output.path), which is gone"
                )
            }
        }
        let ingested = FastqIngestRun.finalOutputURL(folder: root, inputs: [input])
        let extraction = try XCTUnwrap(merged.steps.first { $0.toolName == "TaxonomyExtractionPipeline" })
        XCTAssertEqual(extraction.outputs.map(\.path), [ingested.path], "the extraction's output is the ingested file")
        XCTAssertEqual(
            extraction.outputs.map(\.checksumSHA256), [String(repeating: "b", count: 64)],
            "with the digest of the ingested file"
        )
        XCTAssertEqual(
            extraction.outputs.map { $0.originPath.map { URL(fileURLWithPath: $0).lastPathComponent } },
            ["HSV-1_taxid10298.fastq"], "the rewritten output keeps the removed file as its origin"
        )
        XCTAssertTrue(
            extraction.inputs.contains { URL(fileURLWithPath: $0.path).lastPathComponent == "SRR12486983.fastq.gz" },
            "the extraction still names the source FASTQ it read"
        )
        let ingest = try XCTUnwrap(merged.steps.last)
        XCTAssertEqual(ingest.toolName, "FASTQIngestionPipeline")
        XCTAssertTrue(
            ingest.inputs.contains {
                URL(fileURLWithPath: $0.path).lastPathComponent == "HSV-1_taxid10298.fastq"
                    && $0.checksumSHA256 == String(repeating: "a", count: 64)
            },
            "the ingest step names the original it read, with the digest read before the removal"
        )
        // The path rewrite sets a step's replay argv and command line and never its argv (`GUIImportedProvenanceRehydrator`), so
        // these two are what show a run's own step sent through the folder's path map (landing 24's finding on the W4-6 review's SF1).
        XCTAssertFalse(
            (ingest.durableReplayArgv ?? ingest.argv).contains(ingested.path),
            "the run's own replay command is not rewritten to the ingested file"
        )
        XCTAssertFalse(
            ingest.reproducibleCommand.contains(ingested.path),
            "the run's own command line is not rewritten to the ingested file"
        )
    }

    /// An own record that cannot be read is not removed with its original, and the log says so, since the folder's record
    /// holds no step from it and the file is the only copy (BIO review of RECORDS, SF1).
    func testAnOwnRecordThatCannotBeReadIsKeptAndSaidSo() throws {
        let input = root.appendingPathComponent("HSV-1_taxid10298.fastq")
        try Data(ReadSetFixtures.fastq((1...4).map { "frag\($0)/1" }).utf8).write(to: input)
        let ownRecord = ProvenanceRecorder.fileSidecarURL(for: input)
        try Data("{".utf8).write(to: ownRecord)
        var lines: [String] = []
        let run = try ingestRun(input: input, events: CLIEventEmitter(enabled: true, emit: { lines.append($0) }))

        run.retireSidecars(of: input)

        XCTAssertTrue(FileManager.default.fileExists(atPath: ownRecord.path), "the record that cannot be read stays")
        XCTAssertEqual(
            lines.filter { $0.contains("HSV-1_taxid10298.fastq") }.count,
            1,
            "one log line names the file: \(lines)"
        )
    }

    // MARK: - The records the extraction wrote

    /// The folder's root record, as `extract taxa-collection` leaves it.
    func writeStandingRootRecord(in folder: URL) async throws {
        let runID = await ProvenanceRecorder.shared.beginRun(
            name: "lungfish extract taxa-collection",
            parameters: ["collectionId": .string("sti-pathogens")]
        )
        await ProvenanceRecorder.shared.completeRun(runID, status: .completed)
        try await ProvenanceRecorder.shared.save(runID: runID, to: folder)
    }

    /// The per-file record the extraction writes beside a file (`TaxonomyExtractionPipeline.recordProvenance`): the run
    /// recorded for the file, focused on it. The extraction's options are the run's, and its step names the source FASTQ.
    func writeExtractionRecord(of input: URL, source: URL) async throws {
        let recorder = ProvenanceRecorder.shared
        let runID = await recorder.beginRun(
            name: "Taxonomy Read Extraction",
            parameters: [
                "taxIds": .array([.integer(10298)]),
                "resolvedTaxIds": .array([.integer(10298), .integer(10299)]),
                "extractedReads": .integer(8),
                "sourceFiles": .array([.string(source.path)]),
            ]
        )
        let output = ProvenanceRecorder.fileRecord(url: input, format: .fastq, role: .output)
        await recorder.recordStep(
            runID: runID,
            toolName: "TaxonomyExtractionPipeline",
            toolVersion: WorkflowRun.currentAppVersion,
            command: ["lungfish-cli", "extract", "taxa-collection", "--target", "10298,children,HSV-1"],
            inputs: [ProvenanceRecorder.fileRecord(url: source, format: .fastq, role: .input)],
            outputs: [output],
            exitCode: 0,
            wallTime: 1
        )
        await recorder.completeRun(runID, status: .completed)
        let canonical = await recorder.canonicalEnvelope(for: runID)
        let envelope = try XCTUnwrap(canonical)
        try ProvenanceWriter().write(
            envelope.focusedOnOutput(ProvenanceFileDescriptor(fileRecord: output)),
            toSidecar: ProvenanceRecorder.fileSidecarURL(for: input)
        )
    }

    // MARK: - The record the ingest writes

    /// The run `fastq ingest` makes for `input`, with its events going to `events`.
    func ingestRun(
        input: URL,
        deleteOriginals: Bool = false,
        events: CLIEventEmitter = CLIEventEmitter(enabled: false, emit: { _ in })
    ) throws -> FastqIngestRun {
        let command = try FastqIngestSubcommand.parse(
            [input.path, "--binning", "none", "--skip-clumpify"] + (deleteOriginals ? ["--delete-originals"] : [])
        )
        let urls = command.inputURLs()
        return FastqIngestRun(
            inputs: urls,
            options: command.runOptions(),
            command: command.replayArgv(),
            parameters: command.provenanceParameters(inputs: urls),
            defaults: FastqIngestSubcommand.provenanceDefaults,
            events: events,
            clock: ProvenanceRunClock()
        )
    }

    /// The record `FastqIngestRun.writeRecord` writes into the folder of `input`, with no tool run (the pipeline's result,
    /// the output and its digests are made by hand), merged over the record that stands there.
    func ingestRecord(input: URL, deleteOriginals: Bool = false) async throws -> ProvenanceEnvelope {
        let command = try FastqIngestSubcommand.parse([input.path, "--binning", "none", "--skip-clumpify"])
        let urls = command.inputURLs()
        let options = command.runOptions()
        let run = try ingestRun(input: input, deleteOriginals: deleteOriginals)
        let folder = urls[0].deletingLastPathComponent()
        let output = FastqIngestRun.finalOutputURL(folder: folder, inputs: urls)
        try Data("x".utf8).write(to: output)
        let sidecarURL = FASTQMetadataStore.metadataURL(for: output)
        try Data("{}".utf8).write(to: sidecarURL)
        let originals = urls.map {
            FileRecord(path: $0.path, sha256: String(repeating: "a", count: 64), sizeBytes: 1, format: .fastq, role: .input)
        }
        let outputRecord = FileRecord(
            path: output.path, sha256: String(repeating: "b", count: 64), sizeBytes: 1, format: .fastq, role: .output
        )
        let result = FASTQIngestionResult(
            outputFile: output,
            wasClumpified: false,
            qualityBinning: options.binning,
            originalFilenames: urls.map(\.lastPathComponent),
            originalSizeBytes: 1,
            finalSizeBytes: 1,
            pairingMode: options.pairingMode
        )
        try await run.writeRecord(
            result: result,
            staged: output,
            output: output,
            outputRecord: outputRecord,
            sidecarURL: sidecarURL,
            originals: originals,
            folder: folder
        )
        return try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: folder))
    }
}
